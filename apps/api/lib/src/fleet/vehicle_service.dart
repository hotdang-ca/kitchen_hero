import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/fleet/fleet_exceptions.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages bistro **Vehicle** CRUD, active/inactive lifecycle, and safety
/// lockout invariants against PostgreSQL.
class VehicleService {
  VehicleService({
    required Pool<void> pool,
    required EventBroadcaster eventBroadcaster,
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _clock = clock ?? systemClock;

  static const String _vehicleSelectSql = '''
    SELECT
      v.id,
      v.name,
      v.license_plate,
      v.current_odometer,
      v.status,
      v.is_active,
      (
        SELECT COUNT(*)::int
        FROM condition_reports cr
        WHERE cr.asset_type = 'vehicle'
          AND cr.asset_id = v.id
          AND cr.severity = 'unsafe_do_not_use'
          AND cr.status <> 'resolved'
      ) AS open_unsafe_report_count,
      v.created_by_staff_id,
      v.updated_by_staff_id,
      v.created_at,
      v.updated_at
    FROM vehicles v
  ''';

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final Clock _clock;

  Future<List<Vehicle>> listVehicles({bool includeInactive = false}) async {
    final rows = await _pool.execute(
      Sql.named('''
        $_vehicleSelectSql
        WHERE (@includeInactive OR v.is_active = TRUE)
        ORDER BY v.name ASC, v.id ASC
      '''),
      parameters: <String, Object?>{
        'includeInactive': includeInactive,
      },
    );
    return rows.map(_mapVehicle).toList(growable: false);
  }

  Future<Vehicle> getVehicle({required String vehicleId}) async {
    final normalizedId = _requireUuid(vehicleId);
    final rows = await _pool.execute(
      Sql.named('''
        $_vehicleSelectSql
        WHERE v.id = @id
      '''),
      parameters: <String, Object?>{
        'id': TypedValue(Type.uuid, normalizedId),
      },
    );
    if (rows.isEmpty) {
      throw FleetException.notFound();
    }
    return _mapVehicle(rows.first);
  }

  Future<Vehicle> createVehicle({
    required String actorStaffMemberId,
    required CreateVehicleRequest request,
  }) async {
    final name = _requireNonEmpty(request.name, 'Vehicle name');
    final licensePlate =
        _requireNonEmpty(request.licensePlate, 'License plate');
    if (request.currentOdometer < 0) {
      throw FleetException.validation(
        'Initial odometer reading must be greater than or equal to 0.',
      );
    }

    final nowUtc = _clock().toUtc();
    final rows = await _pool.execute(
      Sql.named('''
        INSERT INTO vehicles (
          name,
          license_plate,
          current_odometer,
          status,
          is_active,
          created_by_staff_id,
          updated_by_staff_id,
          created_at,
          updated_at
        )
        VALUES (
          @name,
          @licensePlate,
          @currentOdometer,
          'parked',
          TRUE,
          @actorId,
          @actorId,
          @now,
          @now
        )
        RETURNING id
      '''),
      parameters: <String, Object?>{
        'name': name,
        'licensePlate': licensePlate,
        'currentOdometer': request.currentOdometer,
        'actorId': TypedValue(Type.uuid, actorStaffMemberId),
        'now': nowUtc,
      },
    );
    final created = await getVehicle(vehicleId: rows.first[0]! as String);
    _publishVehicleUpdated(created);
    return created;
  }

  Future<Vehicle> updateVehicle({
    required String actorStaffMemberId,
    required String vehicleId,
    required UpdateVehicleRequest request,
  }) async {
    final normalizedId = _requireUuid(vehicleId);
    final name = _requireNonEmpty(request.name, 'Vehicle name');
    final licensePlate =
        _requireNonEmpty(request.licensePlate, 'License plate');
    if (request.currentOdometer != null && request.currentOdometer! < 0) {
      throw FleetException.validation(
        'Odometer reading must be greater than or equal to 0.',
      );
    }
    if (request.status == VehicleStatus.inTransit) {
      throw FleetException.validation(
        'Vehicle status "in_transit" is managed automatically by Trips.',
      );
    }

    final nowUtc = _clock().toUtc();
    final updated = await _pool.runTx<Vehicle>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT status, current_odometer
          FROM vehicles
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (existingRows.isEmpty) {
        throw FleetException.notFound();
      }
      final currentStatus =
          VehicleStatus.fromWireValue(existingRows.first[0]! as String);
      final currentOdometer = existingRows.first[1]! as int;

      final nextStatus = request.status ?? currentStatus;
      if (request.status != null &&
          currentStatus == VehicleStatus.inTransit &&
          nextStatus != VehicleStatus.inTransit) {
        throw FleetException.conflict(
          'Cannot change the status of a Vehicle while it is in transit.',
          code: ApiErrorCodes.vehicleInTransit,
        );
      }

      if (request.status == VehicleStatus.parked) {
        final unsafeCountRows = await session.execute(
          Sql.named('''
            SELECT COUNT(*)::int
            FROM condition_reports
            WHERE asset_type = 'vehicle'
              AND asset_id = @vehicleId
              AND severity = 'unsafe_do_not_use'
              AND status <> 'resolved'
          '''),
          parameters: <String, Object?>{
            'vehicleId': TypedValue(Type.uuid, normalizedId),
          },
        );
        final openUnsafeCount = unsafeCountRows.first[0]! as int;
        if (openUnsafeCount > 0) {
          throw FleetException.conflict(
            'Cannot return Vehicle to Parked while $openUnsafeCount '
            'unsafe_do_not_use Condition Report(s) remain open.',
            code: ApiErrorCodes.vehicleUnsafeReportsOpen,
          );
        }
      }

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            name = @name,
            license_plate = @licensePlate,
            current_odometer = @currentOdometer,
            status = @status,
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
          'name': name,
          'licensePlate': licensePlate,
          'currentOdometer': request.currentOdometer ?? currentOdometer,
          'status': nextStatus.wireValue,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'now': nowUtc,
        },
      );

      final rows = await session.execute(
        Sql.named('''
          $_vehicleSelectSql
          WHERE v.id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      return _mapVehicle(rows.first);
    });

    _publishVehicleUpdated(updated);
    return updated;
  }

  Future<Vehicle> deactivateVehicle({
    required String actorStaffMemberId,
    required String vehicleId,
  }) async {
    final normalizedId = _requireUuid(vehicleId);
    final nowUtc = _clock().toUtc();

    final updated = await _pool.runTx<Vehicle>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT status
          FROM vehicles
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (existingRows.isEmpty) {
        throw FleetException.notFound();
      }
      final currentStatus =
          VehicleStatus.fromWireValue(existingRows.first[0]! as String);
      final activeTripRows = await session.execute(
        Sql.named('''
          SELECT id
          FROM trips
          WHERE vehicle_id = @vehicleId
            AND stage IN ('en_route', 'on_non_delivery_trip', 'returning')
          LIMIT 1
        '''),
        parameters: <String, Object?>{
          'vehicleId': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (currentStatus == VehicleStatus.inTransit ||
          activeTripRows.isNotEmpty) {
        throw FleetException.conflict(
          'Cannot deactivate a Vehicle while it is in transit on an active '
          'Trip.',
          code: ApiErrorCodes.vehicleInTransit,
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            is_active = FALSE,
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'now': nowUtc,
        },
      );

      final rows = await session.execute(
        Sql.named('''
          $_vehicleSelectSql
          WHERE v.id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      return _mapVehicle(rows.first);
    });

    _publishVehicleUpdated(updated);
    return updated;
  }

  Future<Vehicle> reactivateVehicle({
    required String actorStaffMemberId,
    required String vehicleId,
  }) async {
    final normalizedId = _requireUuid(vehicleId);
    final nowUtc = _clock().toUtc();

    final updated = await _pool.runTx<Vehicle>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT id
          FROM vehicles
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (existingRows.isEmpty) {
        throw FleetException.notFound();
      }

      await session.execute(
        Sql.named('''
          UPDATE vehicles
          SET
            is_active = TRUE,
            updated_by_staff_id = @actorId,
            updated_at = @now
          WHERE id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'now': nowUtc,
        },
      );

      final rows = await session.execute(
        Sql.named('''
          $_vehicleSelectSql
          WHERE v.id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      return _mapVehicle(rows.first);
    });

    _publishVehicleUpdated(updated);
    return updated;
  }

  void _publishVehicleUpdated(Vehicle vehicle) {
    _eventBroadcaster.publish(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.vehicleUpdated,
      payload: <String, Object?>{
        'vehicleId': vehicle.id,
        'status': vehicle.status.wireValue,
        'isActive': vehicle.isActive,
        'currentOdometer': vehicle.currentOdometer,
        'openUnsafeReportCount': vehicle.openUnsafeReportCount,
      },
    );
  }

  String _requireUuid(String rawId) {
    final trimmed = rawId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw FleetException.notFound();
    }
    return trimmed;
  }

  String _requireNonEmpty(String raw, String fieldLabel) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw FleetException.validation('$fieldLabel is required.');
    }
    return trimmed;
  }

  Vehicle _mapVehicle(ResultRow row) {
    return Vehicle(
      id: row[0]! as String,
      name: row[1]! as String,
      licensePlate: row[2]! as String,
      currentOdometer: row[3]! as int,
      status: VehicleStatus.fromWireValue(row[4]! as String),
      isActive: row[5]! as bool,
      openUnsafeReportCount: row[6]! as int,
      createdByStaffId: row[7] as String?,
      updatedByStaffId: row[8] as String?,
      createdAtUtc: (row[9]! as DateTime).toUtc(),
      updatedAtUtc: (row[10]! as DateTime).toUtc(),
    );
  }
}
