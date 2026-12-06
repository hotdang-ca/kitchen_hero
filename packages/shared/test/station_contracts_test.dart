import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Station contracts', () {
    test('StationDefaultView maps wire values and operational sections', () {
      expect(
        StationDefaultView.fromWireValue('kitchen'),
        StationDefaultView.kitchen,
      );
      expect(
        StationDefaultView.fromWireValue('PACKAGING'),
        StationDefaultView.packaging,
      );
      expect(
        StationDefaultView.kitchen.operationalSection,
        OperationalSection.kitchen,
      );
      expect(
        StationDefaultView.packaging.operationalSection,
        OperationalSection.packaging,
      );
      expect(StationDefaultView.tryFromWireValue('driver'), isNull);
      expect(
        () => StationDefaultView.fromWireValue('unknown'),
        throwsFormatException,
      );
    });

    test('StationStatus maps wire values cleanly', () {
      expect(StationStatus.fromWireValue('unpaired'), StationStatus.unpaired);
      expect(StationStatus.fromWireValue('active'), StationStatus.active);
      expect(StationStatus.fromWireValue('revoked'), StationStatus.revoked);
      expect(
        () => StationStatus.fromWireValue('offline'),
        throwsFormatException,
      );
    });

    test('normalizePairingCode strips whitespace and hyphens and uppercases',
        () {
      expect(normalizePairingCode(' ab12-cd34 '), 'AB12CD34');
      expect(normalizePairingCode('K7M9 P2Q4'), 'K7M9P2Q4');
      expect(normalizePairingCode(''), '');
    });

    test(
        'CreateStationRequest defaults idleTimeoutSeconds to 60 and '
        'round-trips JSON', () {
      const request = CreateStationRequest(
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
      );
      expect(request.idleTimeoutSeconds, defaultStationIdleTimeoutSeconds);
      expect(request.idleTimeoutSeconds, 60);

      final roundTripped = CreateStationRequest.fromJson(request.toJson());
      expect(roundTripped, equals(request));

      final fromMinimalJson = CreateStationRequest.fromJson(
        const <String, Object?>{
          'name': 'Packaging Station',
          'defaultView': 'packaging',
        },
      );
      expect(fromMinimalJson.idleTimeoutSeconds, 60);
      expect(fromMinimalJson.defaultView, StationDefaultView.packaging);
    });

    test(
        'StationSummary, StationListResponse, StationPairingCode, and '
        'StationSession round-trip JSON', () {
      final createdAt = DateTime.utc(2026, 12, 6, 16);
      final pairedAt = DateTime.utc(2026, 12, 6, 16, 5);
      final expiresAt = DateTime.utc(2026, 12, 6, 16, 15);

      final summary = StationSummary(
        id: '11111111-1111-4111-8111-111111111111',
        name: 'Main Kitchen',
        defaultView: StationDefaultView.kitchen,
        idleTimeoutSeconds: 90,
        status: StationStatus.active,
        pairedAtUtc: pairedAt,
        pairingCodeExpiresAtUtc: expiresAt,
        createdAtUtc: createdAt,
        updatedAtUtc: pairedAt,
      );
      expect(StationSummary.fromJson(summary.toJson()), equals(summary));

      final list = StationListResponse(stations: <StationSummary>[summary]);
      expect(StationListResponse.fromJson(list.toJson()), equals(list));

      final pairingCode = StationPairingCode(
        stationId: summary.id,
        pairingCode: 'ABCD-EFGH',
        expiresAtUtc: expiresAt,
      );
      expect(
        StationPairingCode.fromJson(pairingCode.toJson()),
        equals(pairingCode),
      );

      const pairRequest = PairStationRequest(pairingCode: 'ABCD-EFGH');
      expect(
        PairStationRequest.fromJson(pairRequest.toJson()),
        equals(pairRequest),
      );

      final session = StationSession(
        deviceToken: 'khs_device-token-123',
        station: summary,
      );
      expect(StationSession.fromJson(session.toJson()), equals(session));
    });
  });
}
