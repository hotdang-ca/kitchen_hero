import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Station contracts', () {
    test('Station Admin REST path helpers encode Station IDs cleanly', () {
      expect(adminStationsPath, '/api/v1/admin/stations');
      expect(
        adminStationPath('station-1'),
        '/api/v1/admin/stations/station-1',
      );
      expect(
        adminStationPath('id/with space'),
        '/api/v1/admin/stations/id%2Fwith%20space',
      );
      expect(
        adminStationPairingCodePath('station-1'),
        '/api/v1/admin/stations/station-1/pairing_code',
      );
      expect(
        adminStationRevokePath('station-1'),
        '/api/v1/admin/stations/station-1/revoke',
      );
    });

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

    test('UpdateStationRequest round-trips JSON cleanly', () {
      const request = UpdateStationRequest(
        name: 'Line 2 Kitchen',
        defaultView: StationDefaultView.packaging,
        idleTimeoutSeconds: 120,
      );
      expect(UpdateStationRequest.fromJson(request.toJson()), equals(request));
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

    test('isValidStaffPin accepts only exact 4 ASCII digits', () {
      expect(isValidStaffPin('0000'), isTrue);
      expect(isValidStaffPin('4829'), isTrue);
      expect(isValidStaffPin('123'), isFalse);
      expect(isValidStaffPin('12345'), isFalse);
      expect(isValidStaffPin('12a4'), isFalse);
      expect(isValidStaffPin(' 1234'), isFalse);
      expect(isValidStaffPin(''), isFalse);
    });

    test(
        'StationStaffMember, StationRosterResponse, VerifyStationPinRequest, '
        'and StationActingSession round-trip JSON with only safe fields', () {
      const staffMember = StationStaffMember(
        id: '22222222-2222-4222-8222-222222222222',
        displayName: 'Sam Cook',
        roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
      );
      final staffJson = staffMember.toJson();
      expect(
        staffJson.keys.toSet(),
        equals(<String>{'id', 'displayName', 'roles'}),
      );
      expect(StationStaffMember.fromJson(staffJson), equals(staffMember));
      expect(staffMember.initials, 'SC');
      expect(
        const StationStaffMember(
          id: 'id-single',
          displayName: 'Maya',
          roles: <StaffRole>[StaffRole.cook],
        ).initials,
        'MA',
      );

      const roster = StationRosterResponse(
        staffMembers: <StationStaffMember>[staffMember],
      );
      expect(StationRosterResponse.fromJson(roster.toJson()), equals(roster));

      const verifyRequest = VerifyStationPinRequest(
        staffMemberId: '22222222-2222-4222-8222-222222222222',
        pin: '4829',
      );
      expect(
        VerifyStationPinRequest.fromJson(verifyRequest.toJson()),
        equals(verifyRequest),
      );

      final actingSession = StationActingSession(
        actingToken: 'acting-jwt-token',
        expiresAtUtc: DateTime.utc(2026, 12, 6, 16, 30),
        stationId: '11111111-1111-4111-8111-111111111111',
        staffMember: staffMember,
      );
      expect(
        StationActingSession.fromJson(actingSession.toJson()),
        equals(actingSession),
      );
      expect(actingStaffTokenHeader, 'x-acting-staff-token');
    });
  });
}
