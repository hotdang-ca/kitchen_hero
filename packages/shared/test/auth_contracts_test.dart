import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('StaffRole and OperationalSection mapping', () {
    test('defines the five canonical roles with wire values and display names',
        () {
      expect(
        StaffRole.values.map((role) => role.wireValue).toList(),
        equals(<String>['admin', 'manager', 'cook', 'packager', 'driver']),
      );
      expect(
        StaffRole.values.map((role) => role.displayName).toList(),
        equals(<String>['Admin', 'Manager', 'Cook', 'Packager', 'Driver']),
      );
      expect(StaffRole.fromWireValue('admin'), StaffRole.admin);
      expect(StaffRole.tryFromWireValue('unknown'), isNull);
    });

    test('maps single and combined roles to canonical operational sections',
        () {
      expect(
        accessibleSectionsForRoles(const <StaffRole>[StaffRole.cook]),
        equals(const <OperationalSection>[OperationalSection.kitchen]),
      );
      expect(
        accessibleSectionsForRoles(const <StaffRole>[StaffRole.packager]),
        equals(const <OperationalSection>[OperationalSection.packaging]),
      );
      expect(
        accessibleSectionsForRoles(const <StaffRole>[StaffRole.driver]),
        equals(const <OperationalSection>[OperationalSection.driver]),
      );
      expect(
        accessibleSectionsForRoles(const <StaffRole>[StaffRole.manager]),
        equals(const <OperationalSection>[OperationalSection.managerAdmin]),
      );
      expect(
        accessibleSectionsForRoles(const <StaffRole>[StaffRole.admin]),
        equals(const <OperationalSection>[OperationalSection.managerAdmin]),
      );
      expect(
        accessibleSectionsForRoles(
          const <StaffRole>[StaffRole.admin, StaffRole.manager],
        ),
        equals(const <OperationalSection>[OperationalSection.managerAdmin]),
      );
      expect(
        accessibleSectionsForRoles(
          const <StaffRole>[StaffRole.packager, StaffRole.cook],
        ),
        equals(
          const <OperationalSection>[
            OperationalSection.kitchen,
            OperationalSection.packaging,
          ],
        ),
      );
      expect(
        accessibleSectionsForRoles(
          const <StaffRole>[
            StaffRole.driver,
            StaffRole.admin,
            StaffRole.packager,
            StaffRole.cook,
            StaffRole.manager,
          ],
        ),
        equals(
          const <OperationalSection>[
            OperationalSection.kitchen,
            OperationalSection.packaging,
            OperationalSection.driver,
            OperationalSection.managerAdmin,
          ],
        ),
      );
      expect(
        accessibleSectionsForRoles(const <StaffRole>[]),
        isEmpty,
      );
    });
  });

  group('Auth contract DTO JSON round-trips', () {
    test('StaffMemberProfile round-trips through JSON and exposes role helpers',
        () {
      const profile = StaffMemberProfile(
        id: '11111111-1111-4111-8111-111111111111',
        displayName: 'Shelly Cook',
        email: 'shelly@shellysbistro.local',
        roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
        isActive: true,
      );

      final roundTripped = StaffMemberProfile.fromJson(profile.toJson());
      expect(roundTripped, equals(profile));
      expect(roundTripped.hasRole(StaffRole.cook), isTrue);
      expect(roundTripped.hasRole(StaffRole.admin), isFalse);
      expect(
        roundTripped.hasAnyRole(const <StaffRole>[
          StaffRole.admin,
          StaffRole.packager,
        ]),
        isTrue,
      );
      expect(
        roundTripped.accessibleSections,
        equals(
          const <OperationalSection>[
            OperationalSection.kitchen,
            OperationalSection.packaging,
          ],
        ),
      );
    });

    test(
        'IndividualLoginRequest, RefreshSessionRequest, and LogoutRequest '
        'round-trip through JSON', () {
      const login = IndividualLoginRequest(
        email: 'admin@shellysbistro.local',
        password: 'secret-password',
        deviceLabel: 'Manager Web',
      );
      expect(IndividualLoginRequest.fromJson(login.toJson()), equals(login));

      const refresh = RefreshSessionRequest(
        refreshToken: 'opaque-refresh-token',
        deviceLabel: 'Driver Phone',
      );
      expect(
        RefreshSessionRequest.fromJson(refresh.toJson()),
        equals(refresh),
      );

      const logout = LogoutRequest(refreshToken: 'opaque-refresh-token');
      expect(LogoutRequest.fromJson(logout.toJson()), equals(logout));
    });

    test('AuthSession round-trips through JSON preserving UTC timestamps', () {
      final session = AuthSession(
        accessToken: 'jwt-access-token',
        accessTokenExpiresAtUtc: DateTime.utc(2026, 12, 6, 15, 15),
        refreshToken: 'opaque-refresh-token',
        refreshTokenExpiresAtUtc: DateTime.utc(2027, 1, 5, 15),
        staffMember: const StaffMemberProfile(
          id: '22222222-2222-4222-8222-222222222222',
          displayName: 'Bistro Admin',
          email: 'admin@shellysbistro.local',
          roles: <StaffRole>[StaffRole.admin],
          isActive: true,
        ),
      );

      final json = session.toJson();
      final roundTripped = AuthSession.fromJson(json);

      expect(roundTripped, equals(session));
      expect(roundTripped.accessTokenExpiresAtUtc.isUtc, isTrue);
      expect(roundTripped.refreshTokenExpiresAtUtc.isUtc, isTrue);
    });

    test('AuthenticatedIdentity round-trips through JSON', () {
      const identity = AuthenticatedIdentity(
        sessionType: AuthSessionType.individual,
        staffMember: StaffMemberProfile(
          id: '33333333-3333-4333-8333-333333333333',
          displayName: 'Delivery Driver',
          email: 'driver@shellysbistro.local',
          roles: <StaffRole>[StaffRole.driver],
          isActive: true,
        ),
      );

      expect(
        AuthenticatedIdentity.fromJson(identity.toJson()),
        equals(identity),
      );
    });

    test('AdminBootstrapStatus round-trips through JSON', () {
      const bootstrap = AdminBootstrapStatus(
        canonicalRoles: StaffRole.values,
        bistroName: "Shelly's Indigenous Bistro",
        bistroTimezone: 'America/Winnipeg',
      );
      expect(
        AdminBootstrapStatus.fromJson(bootstrap.toJson()),
        equals(bootstrap),
      );
    });
  });
}
