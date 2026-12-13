import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Staff Admin contracts', () {
    test('Staff Admin REST path helpers encode Staff Member IDs cleanly', () {
      expect(adminStaffPath, '/api/v1/admin/staff');
      expect(
        adminStaffMemberPath('staff-1'),
        '/api/v1/admin/staff/staff-1',
      );
      expect(
        adminStaffMemberPath('id/with space'),
        '/api/v1/admin/staff/id%2Fwith%20space',
      );
      expect(
        adminStaffMemberResetPinPath('staff-1'),
        '/api/v1/admin/staff/staff-1/reset_pin',
      );
      expect(
        adminStaffMemberResetPasswordPath('staff-1'),
        '/api/v1/admin/staff/staff-1/reset_password',
      );
      expect(
        adminStaffMemberDeactivatePath('staff-1'),
        '/api/v1/admin/staff/staff-1/deactivate',
      );
      expect(
        adminStaffMemberReactivatePath('staff-1'),
        '/api/v1/admin/staff/staff-1/reactivate',
      );
    });

    test(
        'rolesRequireEmailPassword enforces email+password for privileged '
        'and Driver roles only', () {
      expect(
        rolesRequireEmailPassword(const <StaffRole>[StaffRole.admin]),
        isTrue,
      );
      expect(
        rolesRequireEmailPassword(const <StaffRole>[StaffRole.manager]),
        isTrue,
      );
      expect(
        rolesRequireEmailPassword(const <StaffRole>[StaffRole.driver]),
        isTrue,
      );
      expect(
        rolesRequireEmailPassword(
          const <StaffRole>[StaffRole.cook, StaffRole.driver],
        ),
        isTrue,
      );
      expect(
        rolesRequireEmailPassword(const <StaffRole>[StaffRole.cook]),
        isFalse,
      );
      expect(
        rolesRequireEmailPassword(
          const <StaffRole>[StaffRole.cook, StaffRole.packager],
        ),
        isFalse,
      );
      expect(rolesRequireEmailPassword(const <StaffRole>[]), isFalse);
    });

    test('isValidStaffEmail validates email syntax cleanly', () {
      expect(isValidStaffEmail('cook@shellysbistro.local'), isTrue);
      expect(isValidStaffEmail('  Admin.One+test@bistro.ca  '), isTrue);
      expect(isValidStaffEmail(''), isFalse);
      expect(isValidStaffEmail('   '), isFalse);
      expect(isValidStaffEmail('not-an-email'), isFalse);
      expect(isValidStaffEmail('@bistro.local'), isFalse);
      expect(isValidStaffEmail('cook@'), isFalse);
      expect(isValidStaffEmail('cook@bistro'), isFalse);
      expect(isValidStaffEmail('has space@bistro.local'), isFalse);
    });

    test(
      'StaffMemberSummary and StaffMemberListResponse round-trip JSON and '
      'normalize UTC timestamps',
      () {
        final createdAt = DateTime.utc(2026, 12, 9, 14, 30);
        final updatedAt = DateTime.utc(2026, 12, 9, 15, 45);
        final pinOnlyCook = StaffMemberSummary(
          id: '11111111-1111-4111-8111-111111111111',
          displayName: 'Sam Cook',
          roles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
          isActive: true,
          hasPassword: false,
          hasPin: true,
          createdAtUtc: createdAt,
          updatedAtUtc: updatedAt,
        );
        final pinOnlyJson = pinOnlyCook.toJson();
        expect(pinOnlyJson.containsKey('email'), isFalse);
        expect(StaffMemberSummary.fromJson(pinOnlyJson), equals(pinOnlyCook));
        expect(pinOnlyCook.hasRole(StaffRole.cook), isTrue);
        expect(pinOnlyCook.hasRole(StaffRole.admin), isFalse);
        expect(
          pinOnlyCook.hasAnyRole(const <StaffRole>[StaffRole.packager]),
          isTrue,
        );

        final emailDriver = StaffMemberSummary(
          id: '22222222-2222-4222-8222-222222222222',
          displayName: 'Maya Driver',
          email: 'maya@shellysbistro.local',
          roles: const <StaffRole>[StaffRole.driver],
          isActive: false,
          hasPassword: true,
          hasPin: false,
          createdAtUtc: createdAt,
          updatedAtUtc: updatedAt,
        );
        expect(
          StaffMemberSummary.fromJson(emailDriver.toJson()),
          equals(emailDriver),
        );

        final listResponse = StaffMemberListResponse(
          staffMembers: <StaffMemberSummary>[pinOnlyCook, emailDriver],
        );
        expect(
          StaffMemberListResponse.fromJson(listResponse.toJson()),
          equals(listResponse),
        );
      },
    );

    test(
      'CreateStaffMemberRequest, UpdateStaffMemberRequest, '
      'ResetStaffPinRequest, and ResetStaffPasswordRequest round-trip JSON',
      () {
        const pinOnlyCreate = CreateStaffMemberRequest(
          displayName: 'Sam Cook',
          roles: <StaffRole>[StaffRole.cook],
          pin: '4829',
        );
        final pinOnlyCreateJson = pinOnlyCreate.toJson();
        expect(pinOnlyCreateJson.containsKey('email'), isFalse);
        expect(pinOnlyCreateJson.containsKey('password'), isFalse);
        expect(
          CreateStaffMemberRequest.fromJson(pinOnlyCreateJson),
          equals(pinOnlyCreate),
        );

        const fullCreate = CreateStaffMemberRequest(
          displayName: 'Jordan Manager',
          email: 'jordan@shellysbistro.local',
          password: 'manager-password',
          pin: '1234',
          roles: <StaffRole>[StaffRole.manager, StaffRole.cook],
        );
        expect(
          CreateStaffMemberRequest.fromJson(fullCreate.toJson()),
          equals(fullCreate),
        );

        const updateRequest = UpdateStaffMemberRequest(
          displayName: 'Jordan Senior Manager',
          email: 'jordan.new@shellysbistro.local',
          roles: <StaffRole>[StaffRole.manager, StaffRole.packager],
        );
        expect(
          UpdateStaffMemberRequest.fromJson(updateRequest.toJson()),
          equals(updateRequest),
        );

        const updateClearingEmail = UpdateStaffMemberRequest(
          displayName: 'Sam Cook',
          roles: <StaffRole>[StaffRole.cook],
        );
        expect(
          UpdateStaffMemberRequest.fromJson(updateClearingEmail.toJson()),
          equals(updateClearingEmail),
        );

        const resetPin = ResetStaffPinRequest(pin: '9012');
        expect(
          ResetStaffPinRequest.fromJson(resetPin.toJson()),
          equals(resetPin),
        );

        const resetPassword = ResetStaffPasswordRequest(
          password: 'new-strong-password',
        );
        expect(
          ResetStaffPasswordRequest.fromJson(resetPassword.toJson()),
          equals(resetPassword),
        );
      },
    );
  });
}
