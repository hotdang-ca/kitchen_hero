import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('OfflineMutationOperationType', () {
    test('round-trips every operation type through wireValue', () {
      for (final value in OfflineMutationOperationType.values) {
        expect(
          OfflineMutationOperationType.fromWireValue(value.wireValue),
          value,
        );
        expect(
          OfflineMutationOperationType.tryFromWireValue(value.wireValue),
          value,
        );
        expect(value.displayLabel, isNotEmpty);
      }
      expect(
        OfflineMutationOperationType.tryFromWireValue('unknown_op'),
        isNull,
      );
      expect(
        () => OfflineMutationOperationType.fromWireValue('unknown_op'),
        throwsArgumentError,
      );
    });
  });

  group('OfflineQueueItemStatus', () {
    test('round-trips every status through wireValue', () {
      expect(OfflineQueueItemStatus.pending.wireValue, 'pending');
      expect(OfflineQueueItemStatus.conflict.wireValue, 'conflict');
      expect(
        OfflineQueueItemStatus.needsPinReverification.wireValue,
        'needs_pin_reverification',
      );
      for (final status in OfflineQueueItemStatus.values) {
        expect(
          OfflineQueueItemStatus.fromWireValue(status.wireValue),
          status,
        );
        expect(
          OfflineQueueItemStatus.tryFromWireValue(status.wireValue),
          status,
        );
      }
      expect(OfflineQueueItemStatus.tryFromWireValue('nope'), isNull);
    });
  });

  group('OfflineMutationEntry', () {
    test('round-trips full entry including conflict and PIN metadata', () {
      final entry = OfflineMutationEntry(
        idempotencyKey: '550e8400-e29b-41d4-a716-446655440000',
        operationType: OfflineMutationOperationType.updateChecklistRunItem,
        endpoint: 'PATCH /api/v1/checklists/runs/run-1/items/item-2',
        payload: const <String, Object?>{
          'runId': 'run-1',
          'itemId': 'item-2',
          'request': <String, Object?>{
            'state': 'measured',
            'measurementValue': 3.8,
            'note': 'Cooler #1 ok',
          },
        },
        queuedAtUtc: DateTime.utc(2026, 12, 25, 13, 15),
        sessionScope: 'station:station-kitchen-1',
        actingStaffId: 'staff-cook-1',
        actingStaffDisplayName: 'Alex Cook',
        summary: 'Record Walk-In Temp (3.8 C)',
        status: OfflineQueueItemStatus.conflict,
        attemptCount: 2,
        lastErrorCode: ApiErrorCodes.checklistRunLocked,
        lastErrorMessage: 'Checklist Run is already completed.',
        lastHttpStatusCode: 409,
      );

      final json = entry.toJson();
      final decoded = OfflineMutationEntry.fromJson(json);

      expect(decoded, entry);
      expect(decoded.queuedAtUtc.isUtc, isTrue);
      expect(decoded.status, OfflineQueueItemStatus.conflict);
      expect(decoded.attemptCount, 2);
      expect(decoded.lastErrorCode, ApiErrorCodes.checklistRunLocked);
      expect(decoded.lastHttpStatusCode, 409);
      expect(decoded.actingStaffId, 'staff-cook-1');
      expect(decoded.actingStaffDisplayName, 'Alex Cook');
      expect(decoded.summary, 'Record Walk-In Temp (3.8 C)');
    });

    test('round-trips minimal pending entry with optional fields omitted', () {
      final entry = OfflineMutationEntry(
        idempotencyKey: '6ba7b810-9dad-11d1-80b4-00c04fd430c8',
        operationType: OfflineMutationOperationType.parkTrip,
        endpoint: 'POST /api/v1/trips/trip-7/park',
        payload: const <String, Object?>{
          'tripId': 'trip-7',
          'request': <String, Object?>{'endOdometer': 42150},
        },
        queuedAtUtc: DateTime.utc(2026, 12, 25, 18),
        sessionScope: 'individual:driver-1',
      );

      final decoded = OfflineMutationEntry.fromJson(entry.toJson());
      expect(decoded, entry);
      expect(decoded.status, OfflineQueueItemStatus.pending);
      expect(decoded.attemptCount, 0);
      expect(decoded.actingStaffId, isNull);
      expect(decoded.lastErrorMessage, isNull);
      expect(decoded.lastHttpStatusCode, isNull);
    });

    test('copyWith updates status, error metadata, and clears errors cleanly',
        () {
      final entry = OfflineMutationEntry(
        idempotencyKey: 'key-1',
        operationType: OfflineMutationOperationType.resolvePackItem,
        endpoint: 'PATCH /api/v1/catering/orders/o-1/pack_items/p-1',
        payload: const <String, Object?>{'orderId': 'o-1', 'packItemId': 'p-1'},
        queuedAtUtc: DateTime.utc(2026, 12, 25, 14),
        sessionScope: 'station:station-pack-1',
        actingStaffId: 'staff-pack-1',
      );

      final paused = entry.copyWith(
        status: OfflineQueueItemStatus.needsPinReverification,
        attemptCount: 1,
        lastErrorCode: ApiErrorCodes.tokenExpired,
        lastErrorMessage: 'Acting Staff Member PIN session expired.',
        lastHttpStatusCode: 401,
      );
      expect(paused.status, OfflineQueueItemStatus.needsPinReverification);
      expect(paused.attemptCount, 1);
      expect(paused.lastErrorCode, ApiErrorCodes.tokenExpired);
      expect(paused.lastHttpStatusCode, 401);

      final retried = paused.copyWith(
        status: OfflineQueueItemStatus.pending,
        clearLastError: true,
      );
      expect(retried.status, OfflineQueueItemStatus.pending);
      expect(retried.lastErrorCode, isNull);
      expect(retried.lastErrorMessage, isNull);
      expect(retried.lastHttpStatusCode, isNull);
    });

    test('exposes idempotencyKeyConflict error code', () {
      expect(ApiErrorCodes.idempotencyKeyConflict, 'idempotency_key_conflict');
    });
  });
}
