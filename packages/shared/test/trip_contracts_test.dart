import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Trip enums and paths', () {
    test('TripPurpose wire values round-trip and distinguish non-delivery', () {
      for (final purpose in TripPurpose.values) {
        expect(TripPurpose.fromWireValue(purpose.wireValue), purpose);
        expect(
          TripPurpose.tryFromWireValue(purpose.wireValue.toUpperCase()),
          purpose,
        );
      }
      expect(TripPurpose.cateringDelivery.isNonDelivery, isFalse);
      expect(TripPurpose.supplyRun.isNonDelivery, isTrue);
      expect(TripPurpose.vehicleMaintenance.isNonDelivery, isTrue);
      expect(TripPurpose.otherAuthorized.isNonDelivery, isTrue);
      expect(TripPurpose.tryFromWireValue('unknown'), isNull);
    });

    test('TripStage wire values round-trip and expose active/terminal flags',
        () {
      for (final stage in TripStage.values) {
        expect(TripStage.fromWireValue(stage.wireValue), stage);
        expect(
          TripStage.tryFromWireValue(stage.wireValue.toUpperCase()),
          stage,
        );
      }
      expect(TripStage.assigned.isActive, isFalse);
      expect(TripStage.enRoute.isActive, isTrue);
      expect(TripStage.onNonDeliveryTrip.isActive, isTrue);
      expect(TripStage.returning.isActive, isTrue);
      expect(TripStage.parked.isActive, isFalse);
      expect(TripStage.forceClosed.isActive, isFalse);
      expect(TripStage.cancelled.isActive, isFalse);

      expect(TripStage.parked.isTerminal, isTrue);
      expect(TripStage.forceClosed.isTerminal, isTrue);
      expect(TripStage.cancelled.isTerminal, isTrue);
      expect(TripStage.enRoute.isTerminal, isFalse);
    });

    test('TripStopStage wire values round-trip', () {
      for (final stage in TripStopStage.values) {
        expect(TripStopStage.fromWireValue(stage.wireValue), stage);
        expect(
          TripStopStage.tryFromWireValue(stage.wireValue.toUpperCase()),
          stage,
        );
      }
      expect(TripStopStage.tryFromWireValue('invalid'), isNull);
    });

    test('Trip REST path helpers encode IDs cleanly', () {
      expect(tripsPath, '/api/v1/trips');
      expect(tripNonDeliveryPath, '/api/v1/trips/non_delivery');
      expect(tripPath('trip-1'), '/api/v1/trips/trip-1');
      expect(tripCancelPath('trip/1'), '/api/v1/trips/trip%2F1/cancel');
      expect(tripParkPath('trip/1'), '/api/v1/trips/trip%2F1/park');
    });
  });

  group('Trip DTO JSON round-trips', () {
    test(
        'Trip, TripStop, TripStopOrderSummary, and TripListResponse '
        'round-trip', () {
      final orderSummary = TripStopOrderSummary(
        cateringOrderId: 'order-1',
        clientName: 'Acme Corp',
        orderStatus: CateringOrderStatus.packed,
        deliveryOrPickupAtUtc: DateTime.utc(2026, 12, 23, 17, 30),
        deliveryAddress: '123 Main St',
        packedContainerCount: 4,
        hotContainerCount: 2,
        coldContainerCount: 1,
        dryContainerCount: 1,
        dietaryFlags: const <String>['Nut-Free', 'Gluten-Free'],
      );

      final stop = TripStop(
        id: 'stop-1',
        tripId: 'trip-1',
        sequence: 1,
        destinationLabel: 'Acme HQ',
        address: '123 Main St',
        stage: TripStopStage.pending,
        orders: <TripStopOrderSummary>[orderSummary],
        createdAtUtc: DateTime.utc(2026, 12, 23, 14),
        updatedAtUtc: DateTime.utc(2026, 12, 23, 14),
      );

      final trip = Trip(
        id: 'trip-1',
        vehicleId: 'veh-1',
        vehicleName: 'Sprinter 1',
        vehicleLicensePlate: 'KH-101',
        vehicleStatus: VehicleStatus.parked,
        vehicleCurrentOdometer: 12400,
        driverStaffId: 'driver-1',
        driverName: 'Dana Driver',
        purpose: TripPurpose.cateringDelivery,
        stage: TripStage.assigned,
        stops: <TripStop>[stop],
        createdByStaffId: 'mgr-1',
        createdAtUtc: DateTime.utc(2026, 12, 23, 14),
        updatedAtUtc: DateTime.utc(2026, 12, 23, 14),
      );

      final list = TripListResponse(trips: <Trip>[trip]);
      expect(TripListResponse.fromJson(list.toJson()), list);
    });

    test('CreateAssignedTripRequest and UpdateAssignedTripRequest round-trip',
        () {
      const createReq = CreateAssignedTripRequest(
        vehicleId: 'veh-1',
        driverStaffId: 'driver-1',
        stops: <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Acme HQ',
            address: '123 Main St',
            cateringOrderIds: <String>['order-1', 'order-2'],
          ),
        ],
      );
      expect(
        CreateAssignedTripRequest.fromJson(createReq.toJson()),
        createReq,
      );

      const updateReq = UpdateAssignedTripRequest(
        vehicleId: 'veh-2',
        driverStaffId: 'driver-2',
        stops: <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Beta Tower',
            address: '456 Oak Ave',
            cateringOrderIds: <String>['order-3'],
          ),
        ],
      );
      expect(
        UpdateAssignedTripRequest.fromJson(updateReq.toJson()),
        updateReq,
      );
    });

    test('StartNonDeliveryTripRequest and ParkTripRequest round-trip', () {
      const startReq = StartNonDeliveryTripRequest(
        vehicleId: 'veh-1',
        purpose: TripPurpose.supplyRun,
        purposeNote: 'Picking up produce from market — approved by Alex',
        startOdometer: 12450,
        conditionCheck: TripConditionCheckInput.passed(),
      );
      expect(
        StartNonDeliveryTripRequest.fromJson(startReq.toJson()),
        startReq,
      );

      const parkReq = ParkTripRequest(
        endOdometer: 12478,
        conditionCheck: TripConditionCheckInput.issue(
          severity: ConditionReportSeverity.minor,
          description: 'Small scuff on rear bumper',
          photoMediaId: 'media-1',
        ),
      );
      expect(ParkTripRequest.fromJson(parkReq.toJson()), parkReq);
    });
  });

  group('Pure-Dart Trip validators', () {
    test('validateMonotonicOdometer allows equal or greater integer km', () {
      expect(
        validateMonotonicOdometer(nextOdometer: 12000, minimumOdometer: 12000),
        isNull,
      );
      expect(
        validateMonotonicOdometer(nextOdometer: 12015, minimumOdometer: 12000),
        isNull,
      );

      final lower = validateMonotonicOdometer(
        nextOdometer: 11999,
        minimumOdometer: 12000,
      );
      expect(lower, isNotNull);
      expect(lower!.code, ApiErrorCodes.invalidOdometer);

      final negative = validateMonotonicOdometer(
        nextOdometer: -5,
        minimumOdometer: 0,
      );
      expect(negative, isNotNull);
      expect(negative!.code, ApiErrorCodes.invalidOdometer);
    });

    test('isValidTripStageTransition enforces canonical Trip state machine',
        () {
      expect(
        isValidTripStageTransition(TripStage.assigned, TripStage.enRoute),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.assigned, TripStage.cancelled),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.assigned, TripStage.parked),
        isFalse,
      );
      expect(
        isValidTripStageTransition(TripStage.enRoute, TripStage.returning),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.enRoute, TripStage.forceClosed),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.enRoute, TripStage.parked),
        isFalse,
      );
      expect(
        isValidTripStageTransition(
          TripStage.onNonDeliveryTrip,
          TripStage.parked,
        ),
        isTrue,
      );
      expect(
        isValidTripStageTransition(
          TripStage.onNonDeliveryTrip,
          TripStage.forceClosed,
        ),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.returning, TripStage.parked),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.returning, TripStage.forceClosed),
        isTrue,
      );
      expect(
        isValidTripStageTransition(TripStage.parked, TripStage.enRoute),
        isFalse,
      );
      expect(
        isValidTripStageTransition(TripStage.cancelled, TripStage.assigned),
        isFalse,
      );
    });

    test(
        'isValidTripStopStageTransition enforces driver and force-close '
        'transitions', () {
      expect(
        isValidTripStopStageTransition(
          TripStopStage.pending,
          TripStopStage.enRoute,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.pending,
          TripStopStage.arrived,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.enRoute,
          TripStopStage.arrived,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.arrived,
          TripStopStage.completed,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.pending,
          TripStopStage.completed,
        ),
        isFalse,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.pending,
          TripStopStage.completed,
          isForceClose: true,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.enRoute,
          TripStopStage.skipped,
          isForceClose: true,
        ),
        isTrue,
      );
      expect(
        isValidTripStopStageTransition(
          TripStopStage.completed,
          TripStopStage.skipped,
          isForceClose: true,
        ),
        isFalse,
      );
    });

    test('validateTripConditionCheck requires severity and description on fail',
        () {
      expect(
        validateTripConditionCheck(const TripConditionCheckInput.passed()),
        isNull,
      );
      expect(
        validateTripConditionCheck(
          const TripConditionCheckInput(passed: false),
        ),
        isNotNull,
      );
      expect(
        validateTripConditionCheck(
          const TripConditionCheckInput(
            passed: false,
            severity: ConditionReportSeverity.minor,
            description: '   ',
          ),
        ),
        isNotNull,
      );
      expect(
        validateTripConditionCheck(
          const TripConditionCheckInput.issue(
            severity: ConditionReportSeverity.needsAttention,
            description: 'Low tire pressure warning',
          ),
        ),
        isNull,
      );
    });

    test('validateAssignedTripStops rejects empty stops or duplicate orders',
        () {
      expect(validateAssignedTripStops(const <TripStopInput>[]), isNotNull);
      expect(
        validateAssignedTripStops(const <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Acme',
            address: '123 Main',
            cateringOrderIds: <String>[],
          ),
        ]),
        isNotNull,
      );
      expect(
        validateAssignedTripStops(const <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Stop 1',
            address: '123 Main',
            cateringOrderIds: <String>['order-1'],
          ),
          TripStopInput(
            destinationLabel: 'Stop 2',
            address: '456 Oak',
            cateringOrderIds: <String>['order-1'],
          ),
        ]),
        isNotNull,
      );
      expect(
        validateAssignedTripStops(const <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Stop 1',
            address: '123 Main',
            cateringOrderIds: <String>['order-1', 'order-2'],
          ),
        ]),
        isNull,
      );
    });

    test('Delivery Trip REST paths and DTOs round-trip cleanly', () {
      expect(tripReadyOrdersPath, '/api/v1/trips/ready_orders');
      expect(tripDeliveryPath, '/api/v1/trips/delivery');
      expect(tripStopsPath('trip/1'), '/api/v1/trips/trip%2F1/stops');
      expect(tripStartPath('trip/1'), '/api/v1/trips/trip%2F1/start');
      expect(
        tripStopPath('trip/1', 'stop/2'),
        '/api/v1/trips/trip%2F1/stops/stop%2F2',
      );

      final readyResp = ReadyDeliveryOrdersResponse(
        orders: <TripStopOrderSummary>[
          TripStopOrderSummary(
            cateringOrderId: 'order-1',
            clientName: 'Acme Corp',
            orderStatus: CateringOrderStatus.packed,
            deliveryOrPickupAtUtc: DateTime.utc(2026, 12, 23, 17, 30),
            deliveryAddress: '123 Main St',
            packedContainerCount: 4,
            hotContainerCount: 2,
            coldContainerCount: 1,
            dryContainerCount: 1,
            dietaryFlags: const <String>['Nut-Free'],
          ),
        ],
      );
      expect(
        ReadyDeliveryOrdersResponse.fromJson(readyResp.toJson()),
        readyResp,
      );

      const adjustReq = AdjustAssignedTripStopsRequest(
        stops: <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Acme HQ',
            address: '123 Main St',
            cateringOrderIds: <String>['order-1'],
          ),
        ],
      );
      expect(
        AdjustAssignedTripStopsRequest.fromJson(adjustReq.toJson()),
        adjustReq,
      );

      const loadInput = DriverOrderLoadInput(
        cateringOrderId: 'order-1',
        actualContainerCount: 3,
        varianceType: VarianceType.shorted,
        varianceReason: 'One dry box left on counter',
        note: 'Called manager',
      );
      expect(DriverOrderLoadInput.fromJson(loadInput.toJson()), loadInput);

      const startDeliveryReq = StartDeliveryTripRequest(
        vehicleId: 'veh-1',
        stops: <TripStopInput>[
          TripStopInput(
            destinationLabel: 'Acme HQ',
            address: '123 Main St',
            cateringOrderIds: <String>['order-1'],
          ),
        ],
        orderLoads: <DriverOrderLoadInput>[loadInput],
        startOdometer: 12450,
        conditionCheck: TripConditionCheckInput.passed(),
      );
      expect(
        StartDeliveryTripRequest.fromJson(startDeliveryReq.toJson()),
        startDeliveryReq,
      );

      const startAssignedReq = StartAssignedTripRequest(
        orderLoads: <DriverOrderLoadInput>[loadInput],
        startOdometer: 12450,
        conditionCheck: TripConditionCheckInput.passed(),
      );
      expect(
        StartAssignedTripRequest.fromJson(startAssignedReq.toJson()),
        startAssignedReq,
      );

      const stopUpdateReq = UpdateTripStopRequest(
        stage: TripStopStage.completed,
        gpsLat: 43.6532,
        gpsLng: -79.3832,
        deliveryNote: 'Left with front desk reception',
        deliveryPhotoMediaId: 'media-1',
      );
      expect(
        UpdateTripStopRequest.fromJson(stopUpdateReq.toJson()),
        stopUpdateReq,
      );
    });

    test(
        'validateDriverOrderLoad rejects 0 containers and requires variance '
        'details on mismatch', () {
      final zeroError = validateDriverOrderLoad(
        load: const DriverOrderLoadInput(
          cateringOrderId: 'order-1',
          actualContainerCount: 0,
        ),
        expectedContainerCount: 4,
      );
      expect(zeroError, isNotNull);
      expect(zeroError!.code, ApiErrorCodes.invalidContainerCount);

      expect(
        validateDriverOrderLoad(
          load: const DriverOrderLoadInput(
            cateringOrderId: 'order-1',
            actualContainerCount: 4,
          ),
          expectedContainerCount: 4,
        ),
        isNull,
      );

      final missingReason = validateDriverOrderLoad(
        load: const DriverOrderLoadInput(
          cateringOrderId: 'order-1',
          actualContainerCount: 3,
        ),
        expectedContainerCount: 4,
      );
      expect(missingReason, isNotNull);
      expect(missingReason!.code, ApiErrorCodes.varianceReasonRequired);

      // Default varianceType to shorted when actual < expected.
      const shortWithDefaultType = DriverOrderLoadInput(
        cateringOrderId: 'order-1',
        actualContainerCount: 3,
        varianceReason: 'Missing 1 cold container',
      );
      expect(
        validateDriverOrderLoad(
          load: shortWithDefaultType,
          expectedContainerCount: 4,
        ),
        isNull,
      );
      expect(
        effectiveDriverLoadVarianceType(
          load: shortWithDefaultType,
          expectedContainerCount: 4,
        ),
        VarianceType.shorted,
      );

      // When actual > expected, varianceType is required.
      final extraWithoutType = validateDriverOrderLoad(
        load: const DriverOrderLoadInput(
          cateringOrderId: 'order-1',
          actualContainerCount: 5,
          varianceReason: 'Split hot tray into two containers',
        ),
        expectedContainerCount: 4,
      );
      expect(extraWithoutType, isNotNull);
      expect(extraWithoutType!.code, ApiErrorCodes.validationError);

      expect(
        validateDriverOrderLoad(
          load: const DriverOrderLoadInput(
            cateringOrderId: 'order-1',
            actualContainerCount: 5,
            varianceType: VarianceType.substituted,
            varianceReason: 'Split hot tray into two containers',
          ),
          expectedContainerCount: 4,
        ),
        isNull,
      );
    });

    test('validateUpdateTripStopRequest validates stage, odometer, and GPS',
        () {
      expect(
        validateUpdateTripStopRequest(
          const UpdateTripStopRequest(stage: TripStopStage.enRoute),
        ),
        isNull,
      );
      expect(
        validateUpdateTripStopRequest(
          const UpdateTripStopRequest(stage: TripStopStage.arrived),
        )?.code,
        ApiErrorCodes.invalidOdometer,
      );
      expect(
        validateUpdateTripStopRequest(
          const UpdateTripStopRequest(
            stage: TripStopStage.arrived,
            arrivalOdometer: 12500,
            gpsLat: 43.65,
          ),
        )?.code,
        ApiErrorCodes.validationError,
      );
      expect(
        validateUpdateTripStopRequest(
          const UpdateTripStopRequest(
            stage: TripStopStage.arrived,
            arrivalOdometer: 12500,
            gpsLat: 43.65,
            gpsLng: -79.38,
          ),
        ),
        isNull,
      );
      expect(
        validateUpdateTripStopRequest(
          const UpdateTripStopRequest(stage: TripStopStage.skipped),
        )?.code,
        ApiErrorCodes.validationError,
      );
    });

    test('Force-Close path, enum, DTOs, and validator work cleanly', () {
      expect(
        tripForceClosePath('trip/1'),
        '/api/v1/trips/trip%2F1/force_close',
      );

      for (final disposition in ForceCloseStopDisposition.values) {
        expect(
          ForceCloseStopDisposition.fromWireValue(disposition.wireValue),
          disposition,
        );
        expect(
          ForceCloseStopDisposition.tryFromWireValue(
            disposition.wireValue.toUpperCase(),
          ),
          disposition,
        );
      }
      expect(ForceCloseStopDisposition.tryFromWireValue('unknown'), isNull);

      const req = ForceCloseTripRequest(
        forceCloseNote: 'Driver forgot to park after evening delivery',
        endOdometer: 12610,
        stopDispositions: <ForceCloseStopDispositionInput>[
          ForceCloseStopDispositionInput(
            stopId: 'stop-1',
            disposition: ForceCloseStopDisposition.markDelivered,
          ),
          ForceCloseStopDispositionInput(
            stopId: 'stop-2',
            disposition: ForceCloseStopDisposition.returnToPacked,
          ),
        ],
      );
      expect(ForceCloseTripRequest.fromJson(req.toJson()), req);

      const nonDeliveryReq = ForceCloseTripRequest(
        forceCloseNote: 'Closed by manager after supply run',
      );
      expect(
        ForceCloseTripRequest.fromJson(nonDeliveryReq.toJson()),
        nonDeliveryReq,
      );

      expect(validateForceCloseTripRequest(req), isNull);
      expect(validateForceCloseTripRequest(nonDeliveryReq), isNull);
      expect(
        validateForceCloseTripRequest(
          const ForceCloseTripRequest(forceCloseNote: '   '),
        )?.code,
        ApiErrorCodes.forceCloseNoteRequired,
      );
      expect(
        validateForceCloseTripRequest(
          const ForceCloseTripRequest(
            forceCloseNote: 'Valid note',
            endOdometer: -1,
          ),
        )?.code,
        ApiErrorCodes.invalidOdometer,
      );
      expect(
        validateForceCloseTripRequest(
          const ForceCloseTripRequest(
            forceCloseNote: 'Valid note',
            stopDispositions: <ForceCloseStopDispositionInput>[
              ForceCloseStopDispositionInput(
                stopId: 'stop-1',
                disposition: ForceCloseStopDisposition.markDelivered,
              ),
              ForceCloseStopDispositionInput(
                stopId: 'stop-1',
                disposition: ForceCloseStopDisposition.returnToPacked,
              ),
            ],
          ),
        )?.code,
        ApiErrorCodes.validationError,
      );
    });
  });
}
