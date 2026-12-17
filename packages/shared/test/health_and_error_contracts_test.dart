import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Health contracts JSON round-trips', () {
    test('LivenessStatus round-trips through JSON with UTC timestamp', () {
      final localLike = DateTime.utc(2026, 12, 6, 15, 30, 45);
      final original = LivenessStatus(
        status: 'ok',
        service: 'kitchen_hero_api',
        timestampUtc: localLike,
      );

      final json = original.toJson();
      expect(json, <String, Object?>{
        'status': 'ok',
        'service': 'kitchen_hero_api',
        'timestampUtc': '2026-12-06T15:30:45.000Z',
      });

      final decoded = LivenessStatus.fromJson(json);
      expect(decoded, equals(original));
      expect(decoded.timestampUtc.isUtc, isTrue);
    });

    test('ReadinessStatus round-trips through JSON with dependencies', () {
      final original = ReadinessStatus(
        status: 'ok',
        service: 'kitchen_hero_api',
        bistroName: "Shelly's Indigenous Bistro",
        bistroTimezone: 'America/Winnipeg',
        timestampUtc: DateTime.utc(2026, 12, 6, 16),
        postgres: const DependencyHealth(healthy: true),
        objectStorage: const DependencyHealth(healthy: true),
      );

      final json = original.toJson();
      expect(json, <String, Object?>{
        'status': 'ok',
        'service': 'kitchen_hero_api',
        'bistroName': "Shelly's Indigenous Bistro",
        'bistroTimezone': 'America/Winnipeg',
        'timestampUtc': '2026-12-06T16:00:00.000Z',
        'dependencies': <String, Object?>{
          'postgres': <String, Object?>{'status': 'up'},
          'objectStorage': <String, Object?>{'status': 'up'},
        },
      });

      final decoded = ReadinessStatus.fromJson(json);
      expect(decoded, equals(original));
      expect(decoded.postgres.healthy, isTrue);
      expect(decoded.objectStorage.healthy, isTrue);
    });

    test('DependencyHealth includes diagnostic message when down', () {
      const down = DependencyHealth(
        healthy: false,
        message: 'Connection refused',
      );

      final json = down.toJson();
      expect(json, <String, Object?>{
        'status': 'down',
        'message': 'Connection refused',
      });

      final decoded = DependencyHealth.fromJson(json);
      expect(decoded, equals(down));
      expect(decoded.healthy, isFalse);
      expect(decoded.message, 'Connection refused');
    });
  });

  group('ApiErrorEnvelope JSON round-trips', () {
    test('round-trips minimal error envelope without details', () {
      const original = ApiErrorEnvelope(
        error: ApiError(
          code: 'not_found',
          message: 'Route not found',
        ),
      );

      final json = original.toJson();
      expect(json, <String, Object?>{
        'error': <String, Object?>{
          'code': 'not_found',
          'message': 'Route not found',
        },
      });

      final decoded = ApiErrorEnvelope.fromJson(json);
      expect(decoded, equals(original));
      expect(decoded.error.details, isNull);
    });

    test('round-trips error envelope with structured details', () {
      const original = ApiErrorEnvelope(
        error: ApiError(
          code: 'service_unavailable',
          message: 'One or more required dependencies are unavailable.',
          details: <String, Object?>{
            'dependencies': <String, Object?>{
              'postgres': <String, Object?>{'status': 'up'},
              'objectStorage': <String, Object?>{
                'status': 'down',
                'message': 'Bucket not found',
              },
            },
          },
        ),
      );

      final json = original.toJson();
      final decoded = ApiErrorEnvelope.fromJson(json);

      expect(decoded.error.code, 'service_unavailable');
      expect(
        decoded.error.message,
        'One or more required dependencies are unavailable.',
      );
      expect(decoded.error.details, equals(original.error.details));
    });

    test('defines canonical Sprint 1 wire error codes and round-trips them',
        () {
      const expectedWireCodes = <String, String>{
        'emailAlreadyInUse': 'email_already_in_use',
        'cannotDeactivateSelf': 'cannot_deactivate_self',
        'lastAdminRequired': 'last_admin_required',
        'templateInactive': 'template_inactive',
        'checklistRunLocked': 'checklist_run_locked',
        'photoRequired': 'photo_required',
        'photoLimitExceeded': 'photo_limit_exceeded',
        'conflict': 'conflict',
      };

      const actualWireCodes = <String, String>{
        'emailAlreadyInUse': ApiErrorCodes.emailAlreadyInUse,
        'cannotDeactivateSelf': ApiErrorCodes.cannotDeactivateSelf,
        'lastAdminRequired': ApiErrorCodes.lastAdminRequired,
        'templateInactive': ApiErrorCodes.templateInactive,
        'checklistRunLocked': ApiErrorCodes.checklistRunLocked,
        'photoRequired': ApiErrorCodes.photoRequired,
        'photoLimitExceeded': ApiErrorCodes.photoLimitExceeded,
        'conflict': ApiErrorCodes.conflict,
      };

      expect(actualWireCodes, equals(expectedWireCodes));

      for (final code in actualWireCodes.values) {
        final envelope = ApiErrorEnvelope(
          error: ApiError(code: code, message: 'Error for $code'),
        );
        expect(ApiErrorEnvelope.fromJson(envelope.toJson()), equals(envelope));
      }
    });

    test('defines canonical Sprint 2 wire error codes and round-trips them',
        () {
      const expectedWireCodes = <String, String>{
        'menuItemInactive': 'menu_item_inactive',
        'invalidPackRule': 'invalid_pack_rule',
        'invalidMediaType': 'invalid_media_type',
        'deliveryAddressRequired': 'delivery_address_required',
        'orderNotEditable': 'order_not_editable',
        'orderReopenConfirmationRequired': 'order_reopen_confirmation_required',
        'orderAlreadyCancelled': 'order_already_cancelled',
        'packItemsUnresolved': 'pack_items_unresolved',
        'removedItemsUnacknowledged': 'removed_items_unacknowledged',
        'varianceReasonRequired': 'variance_reason_required',
        'invalidContainerCount': 'invalid_container_count',
      };

      const actualWireCodes = <String, String>{
        'menuItemInactive': ApiErrorCodes.menuItemInactive,
        'invalidPackRule': ApiErrorCodes.invalidPackRule,
        'invalidMediaType': ApiErrorCodes.invalidMediaType,
        'deliveryAddressRequired': ApiErrorCodes.deliveryAddressRequired,
        'orderNotEditable': ApiErrorCodes.orderNotEditable,
        'orderReopenConfirmationRequired':
            ApiErrorCodes.orderReopenConfirmationRequired,
        'orderAlreadyCancelled': ApiErrorCodes.orderAlreadyCancelled,
        'packItemsUnresolved': ApiErrorCodes.packItemsUnresolved,
        'removedItemsUnacknowledged': ApiErrorCodes.removedItemsUnacknowledged,
        'varianceReasonRequired': ApiErrorCodes.varianceReasonRequired,
        'invalidContainerCount': ApiErrorCodes.invalidContainerCount,
      };

      expect(actualWireCodes, equals(expectedWireCodes));

      for (final code in actualWireCodes.values) {
        final envelope = ApiErrorEnvelope(
          error: ApiError(code: code, message: 'Error for $code'),
        );
        expect(ApiErrorEnvelope.fromJson(envelope.toJson()), equals(envelope));
      }
    });
  });
}
