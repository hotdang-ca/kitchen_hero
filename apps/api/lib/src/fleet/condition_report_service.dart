import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/fleet/fleet_exceptions.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages polymorphic **Condition Reports**, photo validation,
/// `unsafe_do_not_use` **Vehicle** safety lockouts, and Manager/Admin
/// acknowledge/resolve workflows.
class ConditionReportService {
  ConditionReportService({
    required Pool<void> pool,
    required EventBroadcaster eventBroadcaster,
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _clock = clock ?? systemClock;

  static const String _reportSelectSql = '''
    SELECT
      cr.id,
      cr.asset_type,
      cr.asset_id,
      CASE
        WHEN cr.asset_type = 'vehicle' AND v.id IS NOT NULL
          THEN v.name || ' (' || v.license_plate || ')'
        ELSE NULL
      END AS asset_label,
      cr.trip_id,
      cr.check_phase,
      cr.reported_by_staff_id,
      reporter.display_name AS reported_by_staff_name,
      cr.severity,
      cr.description,
      cr.photo_media_id,
      cr.status,
      cr.acknowledged_by_staff_id,
      acker.display_name AS acknowledged_by_staff_name,
      cr.acknowledged_at,
      cr.resolved_by_staff_id,
      resolver.display_name AS resolved_by_staff_name,
      cr.resolved_at,
      cr.resolution_note,
      cr.created_at,
      cr.updated_at
    FROM condition_reports cr
    LEFT JOIN vehicles v
      ON cr.asset_type = 'vehicle' AND v.id = cr.asset_id
    LEFT JOIN staff_members reporter
      ON reporter.id = cr.reported_by_staff_id
    LEFT JOIN staff_members acker
      ON acker.id = cr.acknowledged_by_staff_id
    LEFT JOIN staff_members resolver
      ON resolver.id = cr.resolved_by_staff_id
  ''';

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final Clock _clock;

  Future<List<ConditionReport>> listConditionReports({
    ConditionReportAssetType? assetType,
    String? assetId,
    ConditionReportStatus? status,
    ConditionReportSeverity? severity,
  }) async {
    final normalizedAssetId = assetId == null ? null : _requireUuid(assetId);
    final whereClauses = <String>[];
    final parameters = <String, Object?>{};

    if (assetType != null) {
      whereClauses.add('cr.asset_type = @assetType');
      parameters['assetType'] = assetType.wireValue;
    }
    if (normalizedAssetId != null) {
      whereClauses.add('cr.asset_id = @assetId');
      parameters['assetId'] = TypedValue(Type.uuid, normalizedAssetId);
    }
    if (status != null) {
      whereClauses.add('cr.status = @status');
      parameters['status'] = status.wireValue;
    }
    if (severity != null) {
      whereClauses.add('cr.severity = @severity');
      parameters['severity'] = severity.wireValue;
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';
    final rows = await _pool.execute(
      Sql.named('''
        $_reportSelectSql
        $whereSql
        ORDER BY cr.created_at DESC, cr.id DESC
      '''),
      parameters: parameters,
    );
    return rows.map(_mapReport).toList(growable: false);
  }

  Future<ConditionReport> getConditionReport({required String reportId}) async {
    final normalizedId = _requireUuid(
      reportId,
      notFoundMessage: 'Condition Report not found.',
    );
    final rows = await _pool.execute(
      Sql.named('''
        $_reportSelectSql
        WHERE cr.id = @id
      '''),
      parameters: <String, Object?>{
        'id': TypedValue(Type.uuid, normalizedId),
      },
    );
    if (rows.isEmpty) {
      throw FleetException.notFound('Condition Report not found.');
    }
    return _mapReport(rows.first);
  }

  Future<ConditionReport> createStandaloneConditionReport({
    required String actorStaffMemberId,
    required CreateConditionReportRequest request,
  }) async {
    final normalizedAssetId = _requireUuid(request.assetId);
    final description = request.description.trim();
    if (description.isEmpty) {
      throw FleetException.validation(
        'Condition Report description is required.',
      );
    }

    final rawPhotoId = request.photoMediaId?.trim();
    final photoMediaId = (rawPhotoId == null || rawPhotoId.isEmpty)
        ? null
        : _requireUuid(
            rawPhotoId,
            notFoundMessage: 'Photo media object not found.',
          );

    final nowUtc = _clock().toUtc();
    final result = await _pool.runTx<
        ({
          ConditionReport report,
          bool vehicleLockedOutOfService,
          String? vehicleName,
        })>((session) async {
      String? vehicleName;
      if (request.assetType == ConditionReportAssetType.vehicle) {
        final vehicleRows = await session.execute(
          Sql.named('''
            SELECT id, name, status
            FROM vehicles
            WHERE id = @id
            FOR UPDATE
          '''),
          parameters: <String, Object?>{
            'id': TypedValue(Type.uuid, normalizedAssetId),
          },
        );
        if (vehicleRows.isEmpty) {
          throw FleetException.notFound();
        }
        vehicleName = vehicleRows.first[1]! as String;
      }

      if (photoMediaId != null) {
        final mediaRows = await session.execute(
          Sql.named('''
            SELECT id, content_type
            FROM media_objects
            WHERE id = @mediaId
          '''),
          parameters: <String, Object?>{
            'mediaId': TypedValue(Type.uuid, photoMediaId),
          },
        );
        if (mediaRows.isEmpty) {
          throw FleetException.notFound('Photo media object not found.');
        }
        final contentType =
            MediaContentType.tryFromWireValue(mediaRows.first[1]! as String);
        if (contentType == null || !contentType.isImage) {
          throw FleetException.validation(
            'Only image media objects (JPEG, PNG, or WebP) can be attached '
            'to a Condition Report.',
            code: ApiErrorCodes.invalidMediaType,
          );
        }
      }

      final insertedRows = await session.execute(
        Sql.named('''
          INSERT INTO condition_reports (
            asset_type,
            asset_id,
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
            @assetType,
            @assetId,
            'standalone',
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
          'assetType': request.assetType.wireValue,
          'assetId': TypedValue(Type.uuid, normalizedAssetId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'severity': request.severity.wireValue,
          'description': description,
          'photoMediaId': TypedValue<String>(Type.uuid, photoMediaId),
          'now': nowUtc,
        },
      );
      final reportId = insertedRows.first[0]! as String;

      var lockedOutOfService = false;
      if (request.assetType == ConditionReportAssetType.vehicle &&
          request.severity == ConditionReportSeverity.unsafeDoNotUse) {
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
            'vehicleId': TypedValue(Type.uuid, normalizedAssetId),
            'actorId': TypedValue(Type.uuid, actorStaffMemberId),
            'now': nowUtc,
          },
        );
        lockedOutOfService = true;
      }

      final reportRows = await session.execute(
        Sql.named('''
          $_reportSelectSql
          WHERE cr.id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, reportId),
        },
      );
      return (
        report: _mapReport(reportRows.first),
        vehicleLockedOutOfService: lockedOutOfService,
        vehicleName: vehicleName,
      );
    });

    final report = result.report;
    _eventBroadcaster
      ..publish(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.conditionReportCreated,
        payload: <String, Object?>{
          'conditionReportId': report.id,
          'assetType': report.assetType.wireValue,
          'assetId': report.assetId,
          'severity': report.severity.wireValue,
          'status': report.status.wireValue,
        },
      )
      ..publish(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertConditionReportCreated,
        payload: <String, Object?>{
          'conditionReportId': report.id,
          'assetType': report.assetType.wireValue,
          'assetId': report.assetId,
          if (result.vehicleName != null) 'assetName': result.vehicleName,
          'severity': report.severity.wireValue,
        },
      );

    if (result.vehicleLockedOutOfService) {
      _eventBroadcaster
        ..publish(
          topic: EventTopic.trips,
          eventType: RealtimeEventTypes.vehicleUpdated,
          payload: <String, Object?>{
            'vehicleId': report.assetId,
            'status': VehicleStatus.outOfService.wireValue,
          },
        )
        ..publish(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertVehicleOutOfService,
          payload: <String, Object?>{
            'vehicleId': report.assetId,
            if (result.vehicleName != null) 'vehicleName': result.vehicleName,
            'conditionReportId': report.id,
          },
        );
    }

    return report;
  }

  Future<ConditionReport> updateConditionReport({
    required String actorStaffMemberId,
    required String reportId,
    required UpdateConditionReportRequest request,
  }) async {
    final validationError = validateUpdateConditionReportRequest(request);
    if (validationError != null) {
      throw FleetException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final normalizedId = _requireUuid(
      reportId,
      notFoundMessage: 'Condition Report not found.',
    );
    final nowUtc = _clock().toUtc();

    final result = await _pool.runTx<
        ({
          ConditionReport report,
          bool returnedVehicleToParked,
        })>((session) async {
      final existingRows = await session.execute(
        Sql.named('''
          SELECT asset_type, asset_id, status, severity
          FROM condition_reports
          WHERE id = @id
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      if (existingRows.isEmpty) {
        throw FleetException.notFound('Condition Report not found.');
      }
      final assetType = ConditionReportAssetType.fromWireValue(
        existingRows.first[0]! as String,
      );
      final assetId = existingRows.first[1]! as String;
      final currentStatus = ConditionReportStatus.fromWireValue(
        existingRows.first[2]! as String,
      );
      final severity = ConditionReportSeverity.fromWireValue(
        existingRows.first[3]! as String,
      );

      if (currentStatus == ConditionReportStatus.resolved) {
        throw FleetException.conflict(
          'This Condition Report is already resolved.',
        );
      }

      if (request.returnVehicleToParked &&
          (request.status != ConditionReportStatus.resolved ||
              severity != ConditionReportSeverity.unsafeDoNotUse)) {
        throw FleetException.validation(
          'returnVehicleToParked is only allowed when resolving an '
          'unsafe_do_not_use Condition Report.',
        );
      }

      if (request.status == ConditionReportStatus.acknowledged) {
        await session.execute(
          Sql.named('''
            UPDATE condition_reports
            SET
              status = 'acknowledged',
              acknowledged_by_staff_id = COALESCE(
                acknowledged_by_staff_id,
                @actorId
              ),
              acknowledged_at = COALESCE(acknowledged_at, @now),
              updated_at = @now
            WHERE id = @id
          '''),
          parameters: <String, Object?>{
            'id': TypedValue(Type.uuid, normalizedId),
            'actorId': TypedValue(Type.uuid, actorStaffMemberId),
            'now': nowUtc,
          },
        );
      } else {
        await session.execute(
          Sql.named('''
            UPDATE condition_reports
            SET
              status = 'resolved',
              acknowledged_by_staff_id = COALESCE(
                acknowledged_by_staff_id,
                @actorId
              ),
              acknowledged_at = COALESCE(acknowledged_at, @now),
              resolved_by_staff_id = @actorId,
              resolved_at = @now,
              resolution_note = @resolutionNote,
              updated_at = @now
            WHERE id = @id
          '''),
          parameters: <String, Object?>{
            'id': TypedValue(Type.uuid, normalizedId),
            'actorId': TypedValue(Type.uuid, actorStaffMemberId),
            'resolutionNote': request.resolutionNote!.trim(),
            'now': nowUtc,
          },
        );
      }

      var returnedVehicleToParked = false;
      if (request.status == ConditionReportStatus.resolved &&
          request.returnVehicleToParked &&
          assetType == ConditionReportAssetType.vehicle) {
        final vehicleRows = await session.execute(
          Sql.named('''
            SELECT status
            FROM vehicles
            WHERE id = @vehicleId
            FOR UPDATE
          '''),
          parameters: <String, Object?>{
            'vehicleId': TypedValue(Type.uuid, assetId),
          },
        );
        if (vehicleRows.isNotEmpty) {
          final vehicleStatus =
              VehicleStatus.fromWireValue(vehicleRows.first[0]! as String);
          if (vehicleStatus == VehicleStatus.inTransit) {
            throw FleetException.conflict(
              'Cannot return an in-transit Vehicle to Parked.',
              code: ApiErrorCodes.vehicleInTransit,
            );
          }

          final remainingUnsafeRows = await session.execute(
            Sql.named('''
              SELECT COUNT(*)::int
              FROM condition_reports
              WHERE asset_type = 'vehicle'
                AND asset_id = @vehicleId
                AND severity = 'unsafe_do_not_use'
                AND status <> 'resolved'
            '''),
            parameters: <String, Object?>{
              'vehicleId': TypedValue(Type.uuid, assetId),
            },
          );
          final remainingUnsafe = remainingUnsafeRows.first[0]! as int;
          if (remainingUnsafe > 0) {
            throw FleetException.conflict(
              'Cannot return Vehicle to Parked while $remainingUnsafe other '
              'unsafe_do_not_use Condition Report(s) remain open.',
              code: ApiErrorCodes.vehicleUnsafeReportsOpen,
            );
          }

          if (vehicleStatus == VehicleStatus.outOfService) {
            await session.execute(
              Sql.named('''
                UPDATE vehicles
                SET
                  status = 'parked',
                  updated_by_staff_id = @actorId,
                  updated_at = @now
                WHERE id = @vehicleId
              '''),
              parameters: <String, Object?>{
                'vehicleId': TypedValue(Type.uuid, assetId),
                'actorId': TypedValue(Type.uuid, actorStaffMemberId),
                'now': nowUtc,
              },
            );
            returnedVehicleToParked = true;
          }
        }
      }

      final reportRows = await session.execute(
        Sql.named('''
          $_reportSelectSql
          WHERE cr.id = @id
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, normalizedId),
        },
      );
      return (
        report: _mapReport(reportRows.first),
        returnedVehicleToParked: returnedVehicleToParked,
      );
    });

    final report = result.report;
    _eventBroadcaster.publish(
      topic: EventTopic.trips,
      eventType: RealtimeEventTypes.conditionReportUpdated,
      payload: <String, Object?>{
        'conditionReportId': report.id,
        'assetType': report.assetType.wireValue,
        'assetId': report.assetId,
        'severity': report.severity.wireValue,
        'status': report.status.wireValue,
      },
    );

    if (result.returnedVehicleToParked) {
      _eventBroadcaster.publish(
        topic: EventTopic.trips,
        eventType: RealtimeEventTypes.vehicleUpdated,
        payload: <String, Object?>{
          'vehicleId': report.assetId,
          'status': VehicleStatus.parked.wireValue,
        },
      );
    }

    return report;
  }

  String _requireUuid(
    String rawId, {
    String notFoundMessage = 'Vehicle not found.',
  }) {
    final trimmed = rawId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      throw FleetException.notFound(notFoundMessage);
    }
    return trimmed;
  }

  ConditionReport _mapReport(ResultRow row) {
    final photoMediaId = row[10] as String?;
    return ConditionReport(
      id: row[0]! as String,
      assetType: ConditionReportAssetType.fromWireValue(row[1]! as String),
      assetId: row[2]! as String,
      assetLabel: row[3] as String?,
      tripId: row[4] as String?,
      checkPhase: ConditionReportCheckPhase.fromWireValue(row[5]! as String),
      reportedByStaffId: row[6]! as String,
      reportedByStaffName: row[7] as String?,
      severity: ConditionReportSeverity.fromWireValue(row[8]! as String),
      description: row[9]! as String,
      photoMediaId: photoMediaId,
      photoDownloadUrl:
          photoMediaId == null ? null : mediaContentPath(photoMediaId),
      status: ConditionReportStatus.fromWireValue(row[11]! as String),
      acknowledgedByStaffId: row[12] as String?,
      acknowledgedByStaffName: row[13] as String?,
      acknowledgedAtUtc: (row[14] as DateTime?)?.toUtc(),
      resolvedByStaffId: row[15] as String?,
      resolvedByStaffName: row[16] as String?,
      resolvedAtUtc: (row[17] as DateTime?)?.toUtc(),
      resolutionNote: row[18] as String?,
      createdAtUtc: (row[19]! as DateTime).toUtc(),
      updatedAtUtc: (row[20]! as DateTime).toUtc(),
    );
  }
}
