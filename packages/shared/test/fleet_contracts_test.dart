import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Fleet enums', () {
    test('VehicleStatus wire values round-trip', () {
      for (final status in VehicleStatus.values) {
        expect(
          VehicleStatus.fromWireValue(status.wireValue),
          equals(status),
        );
        expect(
          VehicleStatus.tryFromWireValue(' ${status.wireValue.toUpperCase()} '),
          equals(status),
        );
      }
      expect(VehicleStatus.tryFromWireValue('unknown'), isNull);
      expect(
        () => VehicleStatus.fromWireValue('unknown'),
        throwsFormatException,
      );
    });

    test('ConditionReportAssetType wire values round-trip', () {
      for (final assetType in ConditionReportAssetType.values) {
        expect(
          ConditionReportAssetType.fromWireValue(assetType.wireValue),
          equals(assetType),
        );
      }
      expect(ConditionReportAssetType.tryFromWireValue('boat'), isNull);
      expect(
        () => ConditionReportAssetType.fromWireValue('boat'),
        throwsFormatException,
      );
    });

    test('ConditionReportCheckPhase wire values round-trip', () {
      for (final phase in ConditionReportCheckPhase.values) {
        expect(
          ConditionReportCheckPhase.fromWireValue(phase.wireValue),
          equals(phase),
        );
      }
      expect(ConditionReportCheckPhase.tryFromWireValue('mid_trip'), isNull);
      expect(
        () => ConditionReportCheckPhase.fromWireValue('mid_trip'),
        throwsFormatException,
      );
    });

    test('ConditionReportSeverity wire values round-trip', () {
      for (final severity in ConditionReportSeverity.values) {
        expect(
          ConditionReportSeverity.fromWireValue(severity.wireValue),
          equals(severity),
        );
      }
      expect(ConditionReportSeverity.tryFromWireValue('critical'), isNull);
      expect(
        () => ConditionReportSeverity.fromWireValue('critical'),
        throwsFormatException,
      );
    });

    test('ConditionReportStatus wire values round-trip', () {
      for (final status in ConditionReportStatus.values) {
        expect(
          ConditionReportStatus.fromWireValue(status.wireValue),
          equals(status),
        );
      }
      expect(ConditionReportStatus.tryFromWireValue('closed'), isNull);
      expect(
        () => ConditionReportStatus.fromWireValue('closed'),
        throwsFormatException,
      );
    });
  });

  group('Vehicle DTOs', () {
    test('Vehicle and VehicleListResponse round-trip through JSON', () {
      final vehicle = Vehicle(
        id: 'veh-1',
        name: 'Catering Sprinter #1',
        licensePlate: 'SHLY-101',
        currentOdometer: 45210,
        status: VehicleStatus.parked,
        isActive: true,
        createdByStaffId: 'staff-admin',
        updatedByStaffId: 'staff-admin',
        createdAtUtc: DateTime.utc(2026, 12, 18, 9),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 9, 30),
      );

      final parsedVehicle = Vehicle.fromJson(vehicle.toJson());
      expect(parsedVehicle, equals(vehicle));
      expect(parsedVehicle.hashCode, equals(vehicle.hashCode));

      final updated = vehicle.copyWith(
        status: VehicleStatus.outOfService,
        openUnsafeReportCount: 1,
      );
      expect(updated.status, equals(VehicleStatus.outOfService));
      expect(updated.openUnsafeReportCount, equals(1));
      expect(updated.name, equals(vehicle.name));

      final listResponse = VehicleListResponse(vehicles: <Vehicle>[vehicle]);
      final parsedList = VehicleListResponse.fromJson(listResponse.toJson());
      expect(parsedList, equals(listResponse));
    });

    test('CreateVehicleRequest and UpdateVehicleRequest round-trip', () {
      const createRequest = CreateVehicleRequest(
        name: 'Catering Cargo #2',
        licensePlate: 'SHLY-202',
        currentOdometer: 12000,
      );
      expect(
        CreateVehicleRequest.fromJson(createRequest.toJson()),
        equals(createRequest),
      );

      const updateRequest = UpdateVehicleRequest(
        name: 'Catering Cargo #2 (Refitted)',
        licensePlate: 'SHLY-202',
        currentOdometer: 12345,
        status: VehicleStatus.outOfService,
      );
      expect(
        UpdateVehicleRequest.fromJson(updateRequest.toJson()),
        equals(updateRequest),
      );
    });
  });

  group('ConditionReport DTOs', () {
    test('ConditionReport and ConditionReportListResponse round-trip', () {
      final report = ConditionReport(
        id: 'cr-1',
        assetType: ConditionReportAssetType.vehicle,
        assetId: 'veh-1',
        assetLabel: 'Catering Sprinter #1 (SHLY-101)',
        checkPhase: ConditionReportCheckPhase.standalone,
        reportedByStaffId: 'staff-driver',
        reportedByStaffName: 'Alex Driver',
        severity: ConditionReportSeverity.unsafeDoNotUse,
        description: 'Rear left tire has a nail and is losing pressure.',
        photoMediaId: 'media-1',
        photoDownloadUrl: '/api/v1/media/media-1/content',
        status: ConditionReportStatus.resolved,
        acknowledgedByStaffId: 'staff-manager',
        acknowledgedByStaffName: 'Jordan Manager',
        acknowledgedAtUtc: DateTime.utc(2026, 12, 18, 10),
        resolvedByStaffId: 'staff-manager',
        resolvedByStaffName: 'Jordan Manager',
        resolvedAtUtc: DateTime.utc(2026, 12, 18, 11),
        resolutionNote: 'Tire replaced and pressure verified at 55 PSI.',
        createdAtUtc: DateTime.utc(2026, 12, 18, 9, 45),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 11),
      );

      final parsed = ConditionReport.fromJson(report.toJson());
      expect(parsed, equals(report));
      expect(parsed.hashCode, equals(report.hashCode));

      final listResponse = ConditionReportListResponse(
        conditionReports: <ConditionReport>[report],
      );
      expect(
        ConditionReportListResponse.fromJson(listResponse.toJson()),
        equals(listResponse),
      );
    });

    test(
        'CreateConditionReportRequest and UpdateConditionReportRequest '
        'round-trip', () {
      const createRequest = CreateConditionReportRequest(
        assetId: 'veh-1',
        severity: ConditionReportSeverity.needsAttention,
        description: 'Windshield wiper streaking on driver side.',
        photoMediaId: 'media-99',
      );
      expect(
        CreateConditionReportRequest.fromJson(createRequest.toJson()),
        equals(createRequest),
      );

      const updateRequest = UpdateConditionReportRequest(
        status: ConditionReportStatus.resolved,
        resolutionNote: 'Installed new wiper blades.',
        returnVehicleToParked: true,
      );
      expect(
        UpdateConditionReportRequest.fromJson(updateRequest.toJson()),
        equals(updateRequest),
      );
    });

    test(
        'validateUpdateConditionReportRequest enforces resolutionNote on '
        'resolved', () {
      expect(
        validateUpdateConditionReportRequest(
          const UpdateConditionReportRequest(
            status: ConditionReportStatus.open,
          ),
        )?.code,
        equals(ApiErrorCodes.validationError),
      );

      expect(
        validateUpdateConditionReportRequest(
          const UpdateConditionReportRequest(
            status: ConditionReportStatus.acknowledged,
          ),
        ),
        isNull,
      );

      expect(
        validateUpdateConditionReportRequest(
          const UpdateConditionReportRequest(
            status: ConditionReportStatus.resolved,
            resolutionNote: '   ',
          ),
        )?.code,
        equals(ApiErrorCodes.resolutionNoteRequired),
      );

      expect(
        validateUpdateConditionReportRequest(
          const UpdateConditionReportRequest(
            status: ConditionReportStatus.resolved,
            resolutionNote: 'Replaced rear brake pads.',
            returnVehicleToParked: true,
          ),
        ),
        isNull,
      );
    });
  });

  group('Fleet REST path helpers', () {
    test('build canonical URL-encoded paths', () {
      expect(vehiclesPath, equals('/api/v1/vehicles'));
      expect(vehiclePath('veh-1'), equals('/api/v1/vehicles/veh-1'));
      expect(
        vehicleDeactivatePath('veh-1'),
        equals('/api/v1/vehicles/veh-1/deactivate'),
      );
      expect(
        vehicleReactivatePath('veh-1'),
        equals('/api/v1/vehicles/veh-1/reactivate'),
      );
      expect(conditionReportsPath, equals('/api/v1/condition_reports'));
      expect(
        conditionReportPath('cr-1'),
        equals('/api/v1/condition_reports/cr-1'),
      );
    });
  });
}
