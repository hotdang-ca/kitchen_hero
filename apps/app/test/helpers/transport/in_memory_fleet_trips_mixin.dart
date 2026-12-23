part of '../app_test_harness.dart';

mixin _InMemoryFleetTripsMixin on _InMemoryTransportBase {
  /// tests.
  Vehicle seedVehicle({
    required String name,
    required String licensePlate,
    int currentOdometer = 0,
    VehicleStatus status = VehicleStatus.parked,
    bool isActive = true,
  }) {
    final id = 'veh-${++_vehicleSequence}';
    final nowUtc = fakeNowUtc;
    final vehicle = Vehicle(
      id: id,
      name: name,
      licensePlate: licensePlate,
      currentOdometer: currentOdometer,
      status: status,
      isActive: isActive,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[id] = vehicle;
    return vehicle;
  }

  int _countOpenUnsafeReportsForVehicle(String vehicleId) {
    return _conditionReportsById.values
        .where(
          (r) =>
              r.assetType == ConditionReportAssetType.vehicle &&
              r.assetId == vehicleId &&
              r.severity == ConditionReportSeverity.unsafeDoNotUse &&
              r.status != ConditionReportStatus.resolved,
        )
        .length;
  }

  Vehicle _withComputedUnsafeCount(Vehicle vehicle) {
    return vehicle.copyWith(
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
    );
  }

  @override
  Future<List<Vehicle>> listVehicles({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicles = _vehiclesById.values
        .where((v) => includeInactive || v.isActive)
        .map(_withComputedUnsafeCount)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return vehicles;
  }

  @override
  Future<Vehicle> fetchVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicle = _vehiclesById[vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    return _withComputedUnsafeCount(vehicle);
  }

  @override
  Future<Vehicle> createVehicle({
    required String accessToken,
    required CreateVehicleRequest request,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final name = request.name.trim();
    final plate = request.licensePlate.trim();
    if (name.isEmpty || plate.isEmpty || request.currentOdometer < 0) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle name, license plate, and odometer >= 0 are '
              'required.',
        ),
      );
    }
    final id = 'veh-${++_vehicleSequence}';
    final nowUtc = fakeNowUtc;
    final vehicle = Vehicle(
      id: id,
      name: name,
      licensePlate: plate,
      currentOdometer: request.currentOdometer,
      status: VehicleStatus.parked,
      isActive: true,
      createdByStaffId: actor.profile.id,
      updatedByStaffId: actor.profile.id,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[id] = vehicle;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': id,
        'status': vehicle.status.wireValue,
        'isActive': vehicle.isActive,
      },
    );
    return vehicle;
  }

  @override
  Future<Vehicle> updateVehicle({
    required String accessToken,
    required String vehicleId,
    required UpdateVehicleRequest request,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final name = request.name.trim();
    final plate = request.licensePlate.trim();
    if (name.isEmpty ||
        plate.isEmpty ||
        (request.currentOdometer != null && request.currentOdometer! < 0)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle name, license plate, and non-negative odometer are '
              'required.',
        ),
      );
    }
    if (request.status == VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Vehicle status "in_transit" is managed automatically by '
              'Trips.',
        ),
      );
    }
    final nextStatus = request.status ?? existing.status;
    if (request.status != null &&
        existing.status == VehicleStatus.inTransit &&
        nextStatus != VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleInTransit,
          message: 'Cannot change status of an in-transit Vehicle.',
        ),
      );
    }
    if (request.status == VehicleStatus.parked &&
        _countOpenUnsafeReportsForVehicle(vehicleId) > 0) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleUnsafeReportsOpen,
          message: 'Cannot return Vehicle to Parked while unsafe_do_not_use '
              'Condition Reports remain open.',
        ),
      );
    }
    final updated = existing.copyWith(
      name: name,
      licensePlate: plate,
      currentOdometer: request.currentOdometer ?? existing.currentOdometer,
      status: nextStatus,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicleId,
        'status': updated.status.wireValue,
        'isActive': updated.isActive,
      },
    );
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<Vehicle> deactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (existing.status == VehicleStatus.inTransit) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleInTransit,
          message: 'Cannot deactivate a Vehicle while it is in transit.',
        ),
      );
    }
    final updated = existing.copyWith(
      isActive: false,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<Vehicle> reactivateVehicle({
    required String accessToken,
    required String vehicleId,
  }) async {
    final actor = _requireAdminAccessToken(accessToken);
    final existing = _vehiclesById[vehicleId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final updated = existing.copyWith(
      isActive: true,
      updatedByStaffId: actor.profile.id,
      updatedAtUtc: fakeNowUtc,
    );
    _vehiclesById[vehicleId] = updated;
    return _withComputedUnsafeCount(updated);
  }

  @override
  Future<List<ConditionReport>> listConditionReports({
    required String accessToken,
    ConditionReportAssetType? assetType,
    String? assetId,
    ConditionReportStatus? status,
    ConditionReportSeverity? severity,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final reports = _conditionReportsById.values.where((r) {
      if (assetType != null && r.assetType != assetType) return false;
      if (assetId != null && r.assetId != assetId) return false;
      if (status != null && r.status != status) return false;
      if (severity != null && r.severity != severity) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    return reports;
  }

  @override
  Future<ConditionReport> fetchConditionReport({
    required String accessToken,
    required String reportId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final report = _conditionReportsById[reportId];
    if (report == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Condition Report not found.',
        ),
      );
    }
    return report;
  }

  @override
  Future<ConditionReport> createConditionReport({
    required String accessToken,
    required CreateConditionReportRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final vehicle = _vehiclesById[request.assetId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    final description = request.description.trim();
    if (description.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Condition Report description is required.',
        ),
      );
    }
    String? photoDownloadUrl;
    if (request.photoMediaId != null) {
      final media = _mediaById[request.photoMediaId];
      if (media == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Photo media object not found.',
          ),
        );
      }
      if (!media.summary.contentType.isImage) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.invalidMediaType,
            message: 'Only image media objects can be attached.',
          ),
        );
      }
      photoDownloadUrl = media.summary.downloadUrl;
    }

    final id = 'cr-${++_conditionReportSequence}';
    final nowUtc = fakeNowUtc.add(Duration(seconds: _conditionReportSequence));
    final report = ConditionReport(
      id: id,
      assetType: request.assetType,
      assetId: request.assetId,
      assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
      checkPhase: ConditionReportCheckPhase.standalone,
      reportedByStaffId: actor.profile.id,
      reportedByStaffName: actor.profile.displayName,
      severity: request.severity,
      description: description,
      photoMediaId: request.photoMediaId,
      photoDownloadUrl: photoDownloadUrl,
      status: ConditionReportStatus.open,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _conditionReportsById[id] = report;

    if (request.severity == ConditionReportSeverity.unsafeDoNotUse) {
      _vehiclesById[vehicle.id] = vehicle.copyWith(
        status: VehicleStatus.outOfService,
        updatedByStaffId: actor.profile.id,
        updatedAtUtc: nowUtc,
      );
      broadcastTopicEvent(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'status': VehicleStatus.outOfService.wireValue,
        },
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertVehicleOutOfService,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'conditionReportId': id,
        },
      );
    }

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.conditionReportCreated,
      payload: <String, Object?>{
        'conditionReportId': id,
        'assetId': vehicle.id,
        'severity': report.severity.wireValue,
      },
    );
    broadcastTopicEvent(
      topic: EventTopic.alerts,
      eventType: RealtimeEventTypes.alertConditionReportCreated,
      payload: <String, Object?>{
        'conditionReportId': id,
        'assetId': vehicle.id,
        'severity': report.severity.wireValue,
      },
    );
    return report;
  }

  @override
  Future<ConditionReport> updateConditionReport({
    required String accessToken,
    required String reportId,
    required UpdateConditionReportRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateConditionReportRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _conditionReportsById[reportId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Condition Report not found.',
        ),
      );
    }
    if (existing.status == ConditionReportStatus.resolved) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'This Condition Report is already resolved.',
        ),
      );
    }
    if (request.returnVehicleToParked &&
        (request.status != ConditionReportStatus.resolved ||
            existing.severity != ConditionReportSeverity.unsafeDoNotUse)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'returnVehicleToParked is only allowed when resolving an '
              'unsafe_do_not_use Condition Report.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final updated = ConditionReport(
      id: existing.id,
      assetType: existing.assetType,
      assetId: existing.assetId,
      assetLabel: existing.assetLabel,
      tripId: existing.tripId,
      checkPhase: existing.checkPhase,
      reportedByStaffId: existing.reportedByStaffId,
      reportedByStaffName: existing.reportedByStaffName,
      severity: existing.severity,
      description: existing.description,
      photoMediaId: existing.photoMediaId,
      photoDownloadUrl: existing.photoDownloadUrl,
      status: request.status,
      acknowledgedByStaffId: existing.acknowledgedByStaffId ?? actor.profile.id,
      acknowledgedByStaffName:
          existing.acknowledgedByStaffName ?? actor.profile.displayName,
      acknowledgedAtUtc: existing.acknowledgedAtUtc ?? nowUtc,
      resolvedByStaffId: request.status == ConditionReportStatus.resolved
          ? actor.profile.id
          : existing.resolvedByStaffId,
      resolvedByStaffName: request.status == ConditionReportStatus.resolved
          ? actor.profile.displayName
          : existing.resolvedByStaffName,
      resolvedAtUtc: request.status == ConditionReportStatus.resolved
          ? nowUtc
          : existing.resolvedAtUtc,
      resolutionNote: request.status == ConditionReportStatus.resolved
          ? request.resolutionNote!.trim()
          : existing.resolutionNote,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _conditionReportsById[reportId] = updated;

    if (request.status == ConditionReportStatus.resolved &&
        request.returnVehicleToParked &&
        existing.assetType == ConditionReportAssetType.vehicle) {
      final vehicle = _vehiclesById[existing.assetId];
      if (vehicle != null) {
        if (_countOpenUnsafeReportsForVehicle(vehicle.id) > 0) {
          _conditionReportsById[reportId] = existing;
          throw const ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.vehicleUnsafeReportsOpen,
              message: 'Other unsafe_do_not_use Condition Reports remain open.',
            ),
          );
        }
        if (vehicle.status == VehicleStatus.outOfService) {
          _vehiclesById[vehicle.id] = vehicle.copyWith(
            status: VehicleStatus.parked,
            updatedByStaffId: actor.profile.id,
            updatedAtUtc: nowUtc,
          );
          broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.vehicleUpdated,
            payload: <String, Object?>{
              'vehicleId': vehicle.id,
              'status': VehicleStatus.parked.wireValue,
            },
          );
        }
      }
    }

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.conditionReportUpdated,
      payload: <String, Object?>{
        'conditionReportId': reportId,
        'status': updated.status.wireValue,
      },
    );
    return updated;
  }

  Trip _hydrateTrip(Trip trip) {
    final vehicle = _vehiclesById[trip.vehicleId];
    final hydratedStops = trip.stops.map((stop) {
      final hydratedOrders = stop.orders.map((order) {
        final latest = _cateringOrdersById[order.cateringOrderId]?.order;
        if (latest == null) return order;
        return TripStopOrderSummary(
          cateringOrderId: order.cateringOrderId,
          clientName: latest.clientName,
          orderStatus: latest.status,
          deliveryOrPickupAtUtc: latest.handoffAtUtc,
          deliveryAddress: latest.deliveryAddress,
          packedContainerCount: latest.packedContainerCount,
          hotContainerCount: latest.packedHotContainers,
          coldContainerCount: latest.packedColdContainers,
          dryContainerCount: latest.packedDryContainers,
          dietaryFlags: latest.dietaryTags,
        );
      }).toList(growable: false);
      return TripStop(
        id: stop.id,
        tripId: stop.tripId,
        sequence: stop.sequence,
        destinationLabel: stop.destinationLabel,
        address: stop.address,
        stage: stop.stage,
        arrivalOdometer: stop.arrivalOdometer,
        arrivedAtUtc: stop.arrivedAtUtc,
        completedAtUtc: stop.completedAtUtc,
        gpsLat: stop.gpsLat,
        gpsLng: stop.gpsLng,
        deliveryNote: stop.deliveryNote,
        deliveryPhotoMediaId: stop.deliveryPhotoMediaId,
        deliveryPhotoDownloadUrl: stop.deliveryPhotoDownloadUrl,
        orders: hydratedOrders,
        createdAtUtc: stop.createdAtUtc,
        updatedAtUtc: stop.updatedAtUtc,
      );
    }).toList(growable: false);
    return Trip(
      id: trip.id,
      vehicleId: trip.vehicleId,
      vehicleName: vehicle?.name ?? trip.vehicleName,
      vehicleLicensePlate: vehicle?.licensePlate ?? trip.vehicleLicensePlate,
      vehicleStatus: vehicle?.status ?? trip.vehicleStatus,
      vehicleCurrentOdometer:
          vehicle?.currentOdometer ?? trip.vehicleCurrentOdometer,
      driverStaffId: trip.driverStaffId,
      driverName: trip.driverName,
      purpose: trip.purpose,
      purposeNote: trip.purposeNote,
      stage: trip.stage,
      startOdometer: trip.startOdometer,
      endOdometer: trip.endOdometer,
      lastRecordedOdometer: trip.lastRecordedOdometer,
      startConditionPassed: trip.startConditionPassed,
      endConditionPassed: trip.endConditionPassed,
      startedAtUtc: trip.startedAtUtc,
      returnedAtUtc: trip.returnedAtUtc,
      parkedAtUtc: trip.parkedAtUtc,
      forceClosedAtUtc: trip.forceClosedAtUtc,
      forceClosedByStaffId: trip.forceClosedByStaffId,
      forceClosedByStaffName: trip.forceClosedByStaffName,
      forceCloseNote: trip.forceCloseNote,
      createdByStaffId: trip.createdByStaffId,
      stops: hydratedStops,
      createdAtUtc: trip.createdAtUtc,
      updatedAtUtc: trip.updatedAtUtc,
    );
  }

  List<TripStop> _buildStopsForTrip({
    required String tripId,
    required List<TripStopInput> stopInputs,
    required DateTime nowUtc,
    String? ignoreTripId,
  }) {
    final assignedOrderIds = <String>{};
    for (final existing in _tripsById.values) {
      if (existing.id == ignoreTripId ||
          existing.stage == TripStage.cancelled) {
        continue;
      }
      for (final stop in existing.stops) {
        if (stop.stage == TripStopStage.skipped) continue;
        for (final order in stop.orders) {
          assignedOrderIds.add(order.cateringOrderId);
        }
      }
    }

    final stops = <TripStop>[];
    for (var i = 0; i < stopInputs.length; i++) {
      final input = stopInputs[i];
      final summaries = <TripStopOrderSummary>[];
      for (final orderId in input.cateringOrderIds) {
        final detail = _cateringOrdersById[orderId];
        if (detail == null) {
          throw ApiException(
            statusCode: 404,
            error: ApiError(
              code: ApiErrorCodes.notFound,
              message: 'Catering Order "$orderId" not found.',
            ),
          );
        }
        if (detail.order.fulfillmentType != FulfillmentType.delivery) {
          throw const ApiException(
            statusCode: 400,
            error: ApiError(
              code: ApiErrorCodes.validationError,
              message: 'Only delivery Catering Orders can be assigned to a '
                  'Trip.',
            ),
          );
        }
        if (assignedOrderIds.contains(orderId)) {
          throw ApiException(
            statusCode: 409,
            error: ApiError(
              code: ApiErrorCodes.orderAlreadyAssignedToTrip,
              message: 'Catering Order "$orderId" is already assigned to '
                  'another active Trip.',
            ),
          );
        }
        summaries.add(
          TripStopOrderSummary(
            cateringOrderId: detail.order.id,
            clientName: detail.order.clientName,
            orderStatus: detail.order.status,
            deliveryOrPickupAtUtc: detail.order.handoffAtUtc,
            deliveryAddress: detail.order.deliveryAddress,
            packedContainerCount: detail.order.packedContainerCount,
            hotContainerCount: detail.order.packedHotContainers,
            coldContainerCount: detail.order.packedColdContainers,
            dryContainerCount: detail.order.packedDryContainers,
            dietaryFlags: detail.order.dietaryTags,
          ),
        );
      }

      stops.add(
        TripStop(
          id: 'trip-stop-${++_tripStopSequence}',
          tripId: tripId,
          sequence: i + 1,
          destinationLabel: input.destinationLabel.trim(),
          address: input.address.trim(),
          stage: TripStopStage.pending,
          orders: List<TripStopOrderSummary>.unmodifiable(summaries),
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        ),
      );
    }
    return List<TripStop>.unmodifiable(stops);
  }

  @override
  Future<List<Trip>> listTrips({
    required String accessToken,
    TripStage? stage,
    String? driverStaffId,
    String? vehicleId,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final isManager = actor.profile.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    final effectiveDriverId = isManager ? driverStaffId : actor.profile.id;

    final trips = _tripsById.values.map(_hydrateTrip).where((trip) {
      if (stage != null && trip.stage != stage) return false;
      if (effectiveDriverId != null &&
          trip.driverStaffId != effectiveDriverId) {
        return false;
      }
      if (vehicleId != null && trip.vehicleId != vehicleId) return false;
      return true;
    }).toList()
      ..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    return List<Trip>.unmodifiable(trips);
  }

  @override
  Future<Trip> fetchTrip({
    required String accessToken,
    required String tripId,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final trip = _tripsById[tripId];
    if (trip == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    final isManager = actor.profile.hasAnyRole(
      const <StaffRole>[StaffRole.admin, StaffRole.manager],
    );
    if (!isManager && trip.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'You do not have permission to access this Trip.',
        ),
      );
    }
    return _hydrateTrip(trip);
  }

  @override
  Future<Trip> createAssignedTrip({
    required String accessToken,
    required CreateAssignedTripRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null || !vehicle.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available for Trip assignment.',
        ),
      );
    }
    final driver = _accountsById[request.driverStaffId];
    if (driver == null ||
        !driver.profile.isActive ||
        !driver.profile.hasRole(StaffRole.driver)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Assigned Staff Member must be an active Driver.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final tripId = 'trip-${++_tripSequence}';
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
    );
    final trip = Trip(
      id: tripId,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: driver.profile.id,
      driverName: driver.profile.displayName,
      purpose: TripPurpose.cateringDelivery,
      stage: TripStage.assigned,
      stops: stops,
      createdByStaffId: actor.profile.id,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripCreated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return trip;
  }

  @override
  Future<Trip> updateAssignedTrip({
    required String accessToken,
    required String tripId,
    required UpdateAssignedTripRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.tripNotEditable,
          message: 'Only assigned Trips can be edited before departure.',
        ),
      );
    }
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null || !vehicle.isActive) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available for Trip assignment.',
        ),
      );
    }
    final driver = _accountsById[request.driverStaffId];
    if (driver == null ||
        !driver.profile.isActive ||
        !driver.profile.hasRole(StaffRole.driver)) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Assigned Staff Member must be an active Driver.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
      ignoreTripId: tripId,
    );
    final updated = Trip(
      id: existing.id,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: driver.profile.id,
      driverName: driver.profile.displayName,
      purpose: existing.purpose,
      stage: existing.stage,
      stops: stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripUpdated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return updated;
  }

  @override
  Future<Trip> cancelAssignedTrip({
    required String accessToken,
    required String tripId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.cancelled)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only assigned Trips can be cancelled before departure.',
        ),
      );
    }
    final nowUtc = fakeNowUtc;
    final cancelled = Trip(
      id: existing.id,
      vehicleId: existing.vehicleId,
      vehicleName: existing.vehicleName,
      vehicleLicensePlate: existing.vehicleLicensePlate,
      vehicleStatus: existing.vehicleStatus,
      vehicleCurrentOdometer: existing.vehicleCurrentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      stage: TripStage.cancelled,
      stops: existing.stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = cancelled;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripCancelled,
      payload: <String, Object?>{'tripId': tripId},
    );
    return cancelled;
  }

  @override
  Future<List<TripStopOrderSummary>> listReadyDeliveryOrders({
    required String accessToken,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.driver},
    );
    final assignedOrderIds = <String>{
      for (final trip in _tripsById.values)
        if (trip.stage != TripStage.cancelled)
          for (final stop in trip.stops)
            if (stop.stage != TripStopStage.skipped)
              for (final order in stop.orders) order.cateringOrderId,
    };
    final ready = _cateringOrdersById.values
        .where(
          (detail) =>
              detail.order.fulfillmentType == FulfillmentType.delivery &&
              detail.order.status == CateringOrderStatus.packed &&
              !assignedOrderIds.contains(detail.order.id),
        )
        .map(
          (detail) => TripStopOrderSummary(
            cateringOrderId: detail.order.id,
            clientName: detail.order.clientName,
            orderStatus: detail.order.status,
            deliveryOrPickupAtUtc: detail.order.handoffAtUtc,
            deliveryAddress: detail.order.deliveryAddress,
            packedContainerCount: detail.order.packedContainerCount,
            hotContainerCount: detail.order.packedHotContainers,
            coldContainerCount: detail.order.packedColdContainers,
            dryContainerCount: detail.order.packedDryContainers,
            dietaryFlags: detail.order.dietaryTags,
          ),
        )
        .toList()
      ..sort(
        (a, b) => a.deliveryOrPickupAtUtc.compareTo(b.deliveryOrPickupAtUtc),
      );
    return List<TripStopOrderSummary>.unmodifiable(ready);
  }

  @override
  Future<Trip> adjustAssignedTripStops({
    required String accessToken,
    required String tripId,
    required AdjustAssignedTripStopsRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can adjust orders on this Trip.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned ||
        existing.purpose != TripPurpose.cateringDelivery) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.tripNotEditable,
          message: 'Only assigned delivery Trips can be adjusted before '
              'departure.',
        ),
      );
    }
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }

    final priorIds = existing.stops
        .expand((s) => s.orders)
        .map((o) => o.cateringOrderId)
        .toSet();
    for (final stop in request.stops) {
      for (final orderId in stop.cateringOrderIds) {
        if (!priorIds.contains(orderId)) {
          final detail = _cateringOrdersById[orderId];
          if (detail != null &&
              detail.order.status != CateringOrderStatus.packed) {
            throw const ApiException(
              statusCode: 409,
              error: ApiError(
                code: ApiErrorCodes.orderNotPacked,
                message: 'Drivers may only add packed Catering Orders.',
              ),
            );
          }
        }
      }
    }

    final nowUtc = fakeNowUtc;
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
      ignoreTripId: tripId,
    );
    final updated = Trip(
      id: existing.id,
      vehicleId: existing.vehicleId,
      vehicleName: existing.vehicleName,
      vehicleLicensePlate: existing.vehicleLicensePlate,
      vehicleStatus: existing.vehicleStatus,
      vehicleCurrentOdometer: existing.vehicleCurrentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      stage: existing.stage,
      stops: stops,
      createdByStaffId: existing.createdByStaffId,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripUpdated,
      payload: <String, Object?>{'tripId': tripId},
    );
    return _hydrateTrip(updated);
  }

  @override
  Future<Trip> startDeliveryTrip({
    required String accessToken,
    required StartDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final stopError = validateAssignedTripStops(request.stops);
    if (stopError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: stopError.code, message: stopError.message),
      );
    }
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final vehicle = _validateVehicleForDeliveryDeparture(
      vehicleId: request.vehicleId,
      driverStaffId: actor.profile.id,
      startOdometer: request.startOdometer,
    );
    final nowUtc = fakeNowUtc;
    final tripId = 'trip-${++_tripSequence}';
    final stops = _buildStopsForTrip(
      tripId: tripId,
      stopInputs: request.stops,
      nowUtc: nowUtc,
    );
    final orderIds =
        stops.expand((s) => s.orders).map((o) => o.cateringOrderId).toList();
    final loadsByOrderId = _validateOrderLoadsForFake(
      orderIds: orderIds,
      orderLoads: request.orderLoads,
    );

    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      _lockVehicleOutOfServiceFake(
        vehicle: vehicle,
        actor: actor.profile,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        nowUtc: nowUtc,
      );
    }

    return _commitDeliveryDepartureFake(
      tripId: tripId,
      existingTrip: null,
      vehicle: vehicle,
      actor: actor.profile,
      stops: stops,
      loadsByOrderId: loadsByOrderId,
      startOdometer: request.startOdometer,
      conditionCheck: request.conditionCheck,
      nowUtc: nowUtc,
    );
  }

  @override
  Future<Trip> startAssignedTrip({
    required String accessToken,
    required String tripId,
    required StartAssignedTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can start this Trip.',
        ),
      );
    }
    if (existing.stage != TripStage.assigned) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only assigned Trips can be started.',
        ),
      );
    }

    final vehicle = _validateVehicleForDeliveryDeparture(
      vehicleId: existing.vehicleId,
      driverStaffId: actor.profile.id,
      startOdometer: request.startOdometer,
    );
    final orderIds = existing.stops
        .expand((s) => s.orders)
        .map((o) => o.cateringOrderId)
        .toList();
    final loadsByOrderId = _validateOrderLoadsForFake(
      orderIds: orderIds,
      orderLoads: request.orderLoads,
    );

    final nowUtc = fakeNowUtc;
    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      _lockVehicleOutOfServiceFake(
        vehicle: vehicle,
        actor: actor.profile,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        nowUtc: nowUtc,
      );
    }

    return _commitDeliveryDepartureFake(
      tripId: tripId,
      existingTrip: existing,
      vehicle: vehicle,
      actor: actor.profile,
      stops: existing.stops,
      loadsByOrderId: loadsByOrderId,
      startOdometer: request.startOdometer,
      conditionCheck: request.conditionCheck,
      nowUtc: nowUtc,
    );
  }

  @override
  Future<Trip> updateTripStop({
    required String accessToken,
    required String tripId,
    required String stopId,
    required UpdateTripStopRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final validationError = validateUpdateTripStopRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can update Trip Stops.',
        ),
      );
    }
    if (existing.stage != TripStage.enRoute) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Trip Stops can only be updated while en_route.',
        ),
      );
    }

    final stopIndex = existing.stops.indexWhere((s) => s.id == stopId);
    if (stopIndex == -1) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip Stop not found.',
        ),
      );
    }
    final currentStop = existing.stops[stopIndex];
    if (!isValidTripStopStageTransition(currentStop.stage, request.stage)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Invalid Trip Stop stage transition.',
        ),
      );
    }

    final nowUtc = fakeNowUtc;
    var vehicle = _vehiclesById[existing.vehicleId]!;
    var lastOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;

    if (request.stage == TripStopStage.arrived) {
      final odoError = validateMonotonicOdometer(
        nextOdometer: request.arrivalOdometer!,
        minimumOdometer: lastOdo,
        fieldLabel: 'Arrival odometer',
      );
      if (odoError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: odoError.code, message: odoError.message),
        );
      }
      lastOdo = request.arrivalOdometer!;
      vehicle = vehicle.copyWith(
        currentOdometer: lastOdo,
        updatedAtUtc: nowUtc,
      );
      _vehiclesById[vehicle.id] = vehicle;
    }

    final nextStop = TripStop(
      id: currentStop.id,
      tripId: currentStop.tripId,
      sequence: currentStop.sequence,
      destinationLabel: currentStop.destinationLabel,
      address: currentStop.address,
      stage: request.stage,
      arrivalOdometer: request.stage == TripStopStage.arrived
          ? request.arrivalOdometer
          : currentStop.arrivalOdometer,
      arrivedAtUtc: request.stage == TripStopStage.arrived
          ? nowUtc
          : currentStop.arrivedAtUtc,
      completedAtUtc: request.stage == TripStopStage.completed
          ? nowUtc
          : currentStop.completedAtUtc,
      gpsLat: request.gpsLat ?? currentStop.gpsLat,
      gpsLng: request.gpsLng ?? currentStop.gpsLng,
      deliveryNote: request.stage == TripStopStage.completed
          ? (request.deliveryNote?.trim().isEmpty ?? true
              ? null
              : request.deliveryNote!.trim())
          : currentStop.deliveryNote,
      deliveryPhotoMediaId: request.stage == TripStopStage.completed
          ? request.deliveryPhotoMediaId
          : currentStop.deliveryPhotoMediaId,
      deliveryPhotoDownloadUrl: request.stage == TripStopStage.completed &&
              request.deliveryPhotoMediaId != null
          ? mediaContentPath(request.deliveryPhotoMediaId!)
          : currentStop.deliveryPhotoDownloadUrl,
      orders: currentStop.orders,
      createdAtUtc: currentStop.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    if (request.stage == TripStopStage.completed) {
      for (final stopOrder in currentStop.orders) {
        final detail = _cateringOrdersById[stopOrder.cateringOrderId];
        if (detail != null) {
          _cateringOrdersById[detail.order.id] = CateringOrderDetail(
            order: detail.order.copyWith(
              status: CateringOrderStatus.delivered,
              updatedAtUtc: nowUtc,
            ),
            lines: detail.lines,
            packItems: detail.packItems,
            variances: detail.variances,
            handoffs: detail.handoffs,
          );
          broadcastTopicEvent(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderUpdated,
            payload: <String, Object?>{
              'orderId': detail.order.id,
              'status': CateringOrderStatus.delivered.wireValue,
            },
          );
        }
      }
    }

    final nextStops = List<TripStop>.of(existing.stops);
    nextStops[stopIndex] = nextStop;
    final allTerminal = nextStops.every((s) => s.stage.isTerminal);
    final nextTripStage = allTerminal ? TripStage.returning : existing.stage;

    final updated = Trip(
      id: existing.id,
      vehicleId: vehicle.id,
      vehicleName: vehicle.name,
      vehicleLicensePlate: vehicle.licensePlate,
      vehicleStatus: vehicle.status,
      vehicleCurrentOdometer: vehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: nextTripStage,
      startOdometer: existing.startOdometer,
      endOdometer: existing.endOdometer,
      lastRecordedOdometer: lastOdo,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: existing.endConditionPassed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: allTerminal ? nowUtc : existing.returnedAtUtc,
      parkedAtUtc: existing.parkedAtUtc,
      createdByStaffId: existing.createdByStaffId,
      stops: List<TripStop>.unmodifiable(nextStops),
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = updated;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStopUpdated,
      payload: <String, Object?>{'tripId': tripId, 'stopId': stopId},
    );
    return _hydrateTrip(updated);
  }

  Vehicle _validateVehicleForDeliveryDeparture({
    required String vehicleId,
    required String driverStaffId,
    required int startOdometer,
  }) {
    final vehicle = _vehiclesById[vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (!vehicle.isActive || vehicle.status == VehicleStatus.outOfService) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available to start a Trip.',
        ),
      );
    }
    if (vehicle.status == VehicleStatus.inTransit ||
        _tripsById.values.any(
          (t) => t.vehicleId == vehicle.id && t.stage.isActive,
        )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleHasActiveTrip,
          message: 'This Vehicle already has an active Trip.',
        ),
      );
    }
    if (_tripsById.values.any(
      (t) => t.driverStaffId == driverStaffId && t.stage.isActive,
    )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.driverHasActiveTrip,
          message: 'You already have an active Trip in progress.',
        ),
      );
    }
    final odoError = validateMonotonicOdometer(
      nextOdometer: startOdometer,
      minimumOdometer: vehicle.currentOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }
    return vehicle;
  }

  Map<String, DriverOrderLoadInput> _validateOrderLoadsForFake({
    required List<String> orderIds,
    required List<DriverOrderLoadInput> orderLoads,
  }) {
    final byId = <String, DriverOrderLoadInput>{
      for (final l in orderLoads) l.cateringOrderId: l,
    };
    for (final orderId in orderIds) {
      final detail = _cateringOrdersById[orderId];
      if (detail == null) {
        throw ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Catering Order "$orderId" not found.',
          ),
        );
      }
      if (detail.order.status != CateringOrderStatus.packed) {
        throw const ApiException(
          statusCode: 409,
          error: ApiError(
            code: ApiErrorCodes.orderNotPacked,
            message: 'All attached Catering Orders must be packed before '
                'departure.',
          ),
        );
      }
      final load = byId[orderId];
      if (load == null) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.validationError,
            message: 'Loaded Handoff confirmation is required for every order.',
          ),
        );
      }
      final expected = (detail.order.packedContainerCount ?? 1) >= 1
          ? (detail.order.packedContainerCount ?? 1)
          : 1;
      final loadError = validateDriverOrderLoad(
        load: load,
        expectedContainerCount: expected,
      );
      if (loadError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: loadError.code, message: loadError.message),
        );
      }
    }
    return byId;
  }

  Never _lockVehicleOutOfServiceFake({
    required Vehicle vehicle,
    required StaffMemberProfile actor,
    required String description,
    required String? photoMediaId,
    required DateTime nowUtc,
  }) {
    final reportId = 'cr-${++_conditionReportSequence}';
    _conditionReportsById[reportId] = ConditionReport(
      id: reportId,
      assetType: ConditionReportAssetType.vehicle,
      assetId: vehicle.id,
      assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
      checkPhase: ConditionReportCheckPhase.preTrip,
      reportedByStaffId: actor.id,
      reportedByStaffName: actor.displayName,
      severity: ConditionReportSeverity.unsafeDoNotUse,
      description: description,
      photoMediaId: photoMediaId,
      status: ConditionReportStatus.open,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = vehicle.copyWith(
      status: VehicleStatus.outOfService,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicle.id,
        'status': VehicleStatus.outOfService.wireValue,
      },
    );
    throw ApiException(
      statusCode: 409,
      error: ApiError(
        code: ApiErrorCodes.vehicleUnsafeLockout,
        message: 'Trip departure blocked: Vehicle "${vehicle.name}" has been '
            'locked Out of Service.',
      ),
    );
  }

  Trip _commitDeliveryDepartureFake({
    required String tripId,
    required Trip? existingTrip,
    required Vehicle vehicle,
    required StaffMemberProfile actor,
    required List<TripStop> stops,
    required Map<String, DriverOrderLoadInput> loadsByOrderId,
    required int startOdometer,
    required TripConditionCheckInput conditionCheck,
    required DateTime nowUtc,
  }) {
    if (!conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.id,
        reportedByStaffName: actor.displayName,
        severity: conditionCheck.severity!,
        description: conditionCheck.description!.trim(),
        photoMediaId: conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
    }

    final updatedVehicle = vehicle.copyWith(
      status: VehicleStatus.inTransit,
      currentOdometer: startOdometer,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    for (final entry in loadsByOrderId.entries) {
      final orderId = entry.key;
      final load = entry.value;
      final detail = _cateringOrdersById[orderId]!;
      final expected = (detail.order.packedContainerCount ?? 1) >= 1
          ? (detail.order.packedContainerCount ?? 1)
          : 1;
      final handoffId = 'handoff-${++_tokenSequence}';
      final handoff = Handoff(
        id: handoffId,
        cateringOrderId: orderId,
        tripId: tripId,
        handoffType: HandoffType.driverLoad,
        expectedContainerCount: expected,
        actualContainerCount: load.actualContainerCount,
        note: load.note,
        staffMemberId: actor.id,
        staffMemberName: actor.displayName,
        occurredAtUtc: nowUtc,
      );
      final nextVariances = List<CateringVariance>.of(detail.variances);
      if (load.actualContainerCount != expected) {
        final vType = effectiveDriverLoadVarianceType(
          load: load,
          expectedContainerCount: expected,
        )!;
        nextVariances.add(
          CateringVariance(
            id: 'variance-${++_tokenSequence}',
            cateringOrderId: orderId,
            handoffId: handoffId,
            varianceType: vType,
            reason: load.varianceReason!.trim(),
            staffMemberId: actor.id,
            staffMemberName: actor.displayName,
            status: VarianceStatus.open,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      _cateringOrdersById[orderId] = CateringOrderDetail(
        order: detail.order.copyWith(
          status: CateringOrderStatus.loaded,
          updatedAtUtc: nowUtc,
        ),
        lines: detail.lines,
        packItems: detail.packItems,
        variances: List<CateringVariance>.unmodifiable(nextVariances),
        handoffs: List<Handoff>.unmodifiable(<Handoff>[
          ...detail.handoffs,
          handoff,
        ]),
      );
    }

    final trip = Trip(
      id: tripId,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: actor.id,
      driverName: actor.displayName,
      purpose: TripPurpose.cateringDelivery,
      stage: TripStage.enRoute,
      startOdometer: startOdometer,
      lastRecordedOdometer: startOdometer,
      startConditionPassed: conditionCheck.passed,
      startedAtUtc: nowUtc,
      createdByStaffId: existingTrip?.createdByStaffId ?? actor.id,
      stops: stops,
      createdAtUtc: existingTrip?.createdAtUtc ?? nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStarted,
      payload: <String, Object?>{'tripId': tripId},
    );
    return _hydrateTrip(trip);
  }

  @override
  Future<Trip> startNonDeliveryTrip({
    required String accessToken,
    required StartNonDeliveryTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final validationError = validateStartNonDeliveryTripRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final vehicle = _vehiclesById[request.vehicleId];
    if (vehicle == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Vehicle not found.',
        ),
      );
    }
    if (!vehicle.isActive || vehicle.status == VehicleStatus.outOfService) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleNotAvailable,
          message: 'Vehicle is not available to start a Trip.',
        ),
      );
    }
    if (vehicle.status == VehicleStatus.inTransit ||
        _tripsById.values.any(
          (t) => t.vehicleId == vehicle.id && t.stage.isActive,
        )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleHasActiveTrip,
          message: 'This Vehicle already has an active Trip.',
        ),
      );
    }
    if (_tripsById.values.any(
      (t) => t.driverStaffId == actor.profile.id && t.stage.isActive,
    )) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.driverHasActiveTrip,
          message: 'You already have an active Trip in progress.',
        ),
      );
    }
    final odoError = validateMonotonicOdometer(
      nextOdometer: request.startOdometer,
      minimumOdometer: vehicle.currentOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }

    final nowUtc = fakeNowUtc;
    if (!request.conditionCheck.passed &&
        request.conditionCheck.severity ==
            ConditionReportSeverity.unsafeDoNotUse) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: ConditionReportSeverity.unsafeDoNotUse,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      _vehiclesById[vehicle.id] = vehicle.copyWith(
        status: VehicleStatus.outOfService,
        openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
        updatedAtUtc: nowUtc,
      );
      broadcastTopicEvent(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': vehicle.id,
          'status': VehicleStatus.outOfService.wireValue,
        },
      );
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.vehicleUnsafeLockout,
          message: 'Trip departure blocked: Vehicle "${vehicle.name}" has been '
              'locked Out of Service.',
        ),
      );
    }

    final tripId = 'trip-${++_tripSequence}';
    if (!request.conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.preTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: request.conditionCheck.severity!,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
    }

    final updatedVehicle = vehicle.copyWith(
      status: VehicleStatus.inTransit,
      currentOdometer: request.startOdometer,
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final trip = Trip(
      id: tripId,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: actor.profile.id,
      driverName: actor.profile.displayName,
      purpose: request.purpose,
      purposeNote: request.purposeNote.trim(),
      stage: TripStage.onNonDeliveryTrip,
      startOdometer: request.startOdometer,
      lastRecordedOdometer: request.startOdometer,
      startConditionPassed: request.conditionCheck.passed,
      startedAtUtc: nowUtc,
      createdByStaffId: actor.profile.id,
      stops: const <TripStop>[],
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = trip;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripStarted,
      payload: <String, Object?>{'tripId': tripId},
    );
    return trip;
  }

  @override
  Future<Trip> parkTrip({
    required String accessToken,
    required String tripId,
    required ParkTripRequest request,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.driver},
    );
    final checkError = validateTripConditionCheck(request.conditionCheck);
    if (checkError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: checkError.code, message: checkError.message),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (existing.driverStaffId != actor.profile.id) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only the assigned Driver can park this Trip.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.parked)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Trip cannot be parked from its current stage.',
        ),
      );
    }
    final vehicle = _vehiclesById[existing.vehicleId]!;
    final minOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;
    final odoError = validateMonotonicOdometer(
      nextOdometer: request.endOdometer,
      minimumOdometer: minOdo,
      fieldLabel: 'End odometer',
    );
    if (odoError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(code: odoError.code, message: odoError.message),
      );
    }

    final nowUtc = fakeNowUtc;
    var lockOutOfService = false;
    if (!request.conditionCheck.passed) {
      final reportId = 'cr-${++_conditionReportSequence}';
      _conditionReportsById[reportId] = ConditionReport(
        id: reportId,
        assetType: ConditionReportAssetType.vehicle,
        assetId: vehicle.id,
        assetLabel: '${vehicle.name} (${vehicle.licensePlate})',
        tripId: tripId,
        checkPhase: ConditionReportCheckPhase.postTrip,
        reportedByStaffId: actor.profile.id,
        reportedByStaffName: actor.profile.displayName,
        severity: request.conditionCheck.severity!,
        description: request.conditionCheck.description!.trim(),
        photoMediaId: request.conditionCheck.photoMediaId,
        status: ConditionReportStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      if (request.conditionCheck.severity ==
          ConditionReportSeverity.unsafeDoNotUse) {
        lockOutOfService = true;
      }
    }

    final nextVehicleStatus =
        (lockOutOfService || _countOpenUnsafeReportsForVehicle(vehicle.id) > 0)
            ? VehicleStatus.outOfService
            : VehicleStatus.parked;
    final updatedVehicle = vehicle.copyWith(
      status: nextVehicleStatus,
      currentOdometer: request.endOdometer,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final parked = Trip(
      id: existing.id,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: TripStage.parked,
      startOdometer: existing.startOdometer,
      endOdometer: request.endOdometer,
      lastRecordedOdometer: request.endOdometer,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: request.conditionCheck.passed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: existing.returnedAtUtc,
      parkedAtUtc: nowUtc,
      createdByStaffId: existing.createdByStaffId,
      stops: existing.stops,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = parked;
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripParked,
      payload: <String, Object?>{'tripId': tripId},
    );
    return parked;
  }

  @override
  Future<Trip> forceCloseTrip({
    required String accessToken,
    required String tripId,
    required ForceCloseTripRequest request,
  }) async {
    final actor = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateForceCloseTripRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _tripsById[tripId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Trip not found.',
        ),
      );
    }
    if (!isValidTripStageTransition(existing.stage, TripStage.forceClosed)) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.invalidTripStageTransition,
          message: 'Only active Trips can be force-closed.',
        ),
      );
    }

    final vehicle = _vehiclesById[existing.vehicleId]!;
    final minOdo = existing.lastRecordedOdometer ?? vehicle.currentOdometer;
    if (request.endOdometer != null) {
      final odoError = validateMonotonicOdometer(
        nextOdometer: request.endOdometer!,
        minimumOdometer: minOdo,
        fieldLabel: 'Closing odometer',
      );
      if (odoError != null) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(code: odoError.code, message: odoError.message),
        );
      }
    }

    final dispositionsByStopId = <String, ForceCloseStopDisposition>{
      for (final d in request.stopDispositions) d.stopId.trim(): d.disposition,
    };
    final stopsById = <String, TripStop>{
      for (final s in existing.stops) s.id: s,
    };
    for (final submittedStopId in dispositionsByStopId.keys) {
      final stop = stopsById[submittedStopId];
      if (stop == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Trip Stop not found.',
          ),
        );
      }
      if (stop.stage.isTerminal) {
        throw const ApiException(
          statusCode: 409,
          error: ApiError(
            code: ApiErrorCodes.invalidTripStageTransition,
            message: 'Completed or skipped Trip Stops cannot receive a '
                'Force-Close disposition.',
          ),
        );
      }
    }

    final incompleteStops =
        existing.stops.where((s) => !s.stage.isTerminal).toList();
    for (final stop in incompleteStops) {
      if (!dispositionsByStopId.containsKey(stop.id)) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.stopDispositionRequired,
            message: 'An explicit disposition is required for every '
                'non-completed Trip Stop.',
          ),
        );
      }
    }

    final nowUtc = fakeNowUtc;
    final transitionedOrders =
        <({String orderId, CateringOrderStatus status})>[];
    final updatedStops = existing.stops.map((stop) {
      if (stop.stage.isTerminal) {
        return stop;
      }
      final disposition = dispositionsByStopId[stop.id]!;
      final nextStopStage =
          disposition == ForceCloseStopDisposition.markDelivered
              ? TripStopStage.completed
              : TripStopStage.skipped;
      final nextOrderStatus =
          disposition == ForceCloseStopDisposition.markDelivered
              ? CateringOrderStatus.delivered
              : CateringOrderStatus.packed;

      for (final stopOrder in stop.orders) {
        final detail = _cateringOrdersById[stopOrder.cateringOrderId];
        if (detail != null &&
            detail.order.status == CateringOrderStatus.loaded) {
          _cateringOrdersById[stopOrder.cateringOrderId] = CateringOrderDetail(
            order: detail.order.copyWith(
              status: nextOrderStatus,
              updatedAtUtc: nowUtc,
            ),
            lines: detail.lines,
            packItems: detail.packItems,
            variances: detail.variances,
            handoffs: detail.handoffs,
          );
          transitionedOrders.add(
            (orderId: stopOrder.cateringOrderId, status: nextOrderStatus),
          );
        }
      }

      return TripStop(
        id: stop.id,
        tripId: stop.tripId,
        sequence: stop.sequence,
        destinationLabel: stop.destinationLabel,
        address: stop.address,
        stage: nextStopStage,
        arrivalOdometer: stop.arrivalOdometer,
        arrivedAtUtc: stop.arrivedAtUtc,
        completedAtUtc: nextStopStage == TripStopStage.completed
            ? nowUtc
            : stop.completedAtUtc,
        gpsLat: stop.gpsLat,
        gpsLng: stop.gpsLng,
        deliveryNote: stop.deliveryNote,
        deliveryPhotoMediaId: stop.deliveryPhotoMediaId,
        deliveryPhotoDownloadUrl: stop.deliveryPhotoDownloadUrl,
        orders: stop.orders,
        createdAtUtc: stop.createdAtUtc,
        updatedAtUtc: nowUtc,
      );
    }).toList(growable: false);

    final nextVehicleStatus = (vehicle.status == VehicleStatus.outOfService ||
            _countOpenUnsafeReportsForVehicle(vehicle.id) > 0)
        ? VehicleStatus.outOfService
        : VehicleStatus.parked;
    final nextOdometer = request.endOdometer ?? vehicle.currentOdometer;
    final updatedVehicle = vehicle.copyWith(
      status: nextVehicleStatus,
      currentOdometer: nextOdometer,
      openUnsafeReportCount: _countOpenUnsafeReportsForVehicle(vehicle.id),
      updatedAtUtc: nowUtc,
    );
    _vehiclesById[vehicle.id] = updatedVehicle;

    final closed = Trip(
      id: existing.id,
      vehicleId: updatedVehicle.id,
      vehicleName: updatedVehicle.name,
      vehicleLicensePlate: updatedVehicle.licensePlate,
      vehicleStatus: updatedVehicle.status,
      vehicleCurrentOdometer: updatedVehicle.currentOdometer,
      driverStaffId: existing.driverStaffId,
      driverName: existing.driverName,
      purpose: existing.purpose,
      purposeNote: existing.purposeNote,
      stage: TripStage.forceClosed,
      startOdometer: existing.startOdometer,
      endOdometer: request.endOdometer ?? existing.endOdometer,
      lastRecordedOdometer:
          request.endOdometer ?? existing.lastRecordedOdometer,
      startConditionPassed: existing.startConditionPassed,
      endConditionPassed: existing.endConditionPassed,
      startedAtUtc: existing.startedAtUtc,
      returnedAtUtc: existing.returnedAtUtc,
      parkedAtUtc: existing.parkedAtUtc,
      forceClosedAtUtc: nowUtc,
      forceClosedByStaffId: actor.profile.id,
      forceClosedByStaffName: actor.profile.displayName,
      forceCloseNote: request.forceCloseNote.trim(),
      createdByStaffId: existing.createdByStaffId,
      stops: List<TripStop>.unmodifiable(updatedStops),
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _tripsById[tripId] = closed;

    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.tripForceClosed,
      payload: <String, Object?>{'tripId': tripId},
    );
    broadcastTopicEvent(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': updatedVehicle.id,
        'status': updatedVehicle.status.wireValue,
        'currentOdometer': updatedVehicle.currentOdometer,
      },
    );
    for (final order in transitionedOrders) {
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderUpdated,
        payload: <String, Object?>{
          'orderId': order.orderId,
          'status': order.status.wireValue,
        },
      );
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderUpdated,
        payload: <String, Object?>{
          'orderId': order.orderId,
          'status': order.status.wireValue,
        },
      );
    }

    return _hydrateTrip(closed);
  }
}
