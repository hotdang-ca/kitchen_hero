import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: "Shelly's Indigenous Bistro",
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 6, 16, 30),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@shellysbistro.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _multiRoleKitchenStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Multi',
  email: 'sam@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Maya Driver',
  email: 'maya@shellysbistro.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

const StaffMemberProfile _managerDriverStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Jordan Manager',
  email: 'jordan@shellysbistro.local',
  roles: <StaffRole>[StaffRole.manager, StaffRole.driver],
  isActive: true,
);

Future<void> _submitLogin(
  WidgetTester tester, {
  required String email,
  required String password,
}) async {
  await tester.enterText(
    find.byKey(const Key('login_email_field')),
    email,
  );
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    password,
  );
  await tester.tap(find.byKey(const Key('login_submit_button')));
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Individual login, persistence, expiry & adaptive shell '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'shows clear invalid-credential error and signs in on valid Admin '
        'credentials, persisting session across app reload and signing out '
        'cleanly',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');
          final storage = InMemorySessionStorage();
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Invalid credentials show clear feedback and stay on login screen.
          await _submitLogin(
            tester,
            email: 'admin@shellysbistro.local',
            password: 'wrong-password',
          );
          expect(find.text('Invalid email or password.'), findsOneWidget);
          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(await storage.readSession(), isNull);

          // Valid login navigates to Web sidebar shell showing only
          // Manager/Admin for Admin-only Staff Member.
          await _submitLogin(
            tester,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );
          final webDrawer = find.byType(NavigationDrawer);
          expect(webDrawer, findsOneWidget);
          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
          expect(find.text('Bistro Admin'), findsWidgets);
          expect(
            find.descendant(of: webDrawer, matching: find.text('Kitchen')),
            findsNothing,
          );
          expect(
            find.descendant(of: webDrawer, matching: find.text('Packaging')),
            findsNothing,
          );
          expect(
            find.descendant(of: webDrawer, matching: find.text('Driver')),
            findsNothing,
          );
          expect(await storage.readSession(), isNotNull);

          // Simulating an app reload restores the persisted session.
          await harness.pumpApp(tester);
          await tester.pumpAndSettle();
          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
          expect(find.byKey(const Key('login_submit_button')), findsNothing);

          // Sign out revokes the refresh token, clears storage, and returns to
          // login screen (and stays signed out after reload).
          await tester.tap(find.byKey(const Key('sign_out_button')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(await storage.readSession(), isNull);
          expect(transport.logoutCount, 1);

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
        },
      );

      testWidgets(
        'transparently rotates refresh token on expired access token across '
        'reload, and returns to login with expired-session notice when refresh '
        'token expires or Staff Member is deactivated',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_driverStaff, password: 'driver-password');
          final storage = InMemorySessionStorage();
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          await _submitLogin(
            tester,
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
          );
          expect(find.text('Driver Workspace'), findsOneWidget);
          final firstStored = await storage.readSession();
          expect(firstStored, isNotNull);

          // Transient network error on reload preserves persisted session and
          // recovers cleanly once connectivity returns.
          transport.failAuthWithNetworkError = true;
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(find.textContaining('preserved'), findsOneWidget);
          expect(await storage.readSession(), isNotNull);

          transport.failAuthWithNetworkError = false;
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();
          expect(find.text('Driver Workspace'), findsOneWidget);

          // Expire access token only; reload should transparently refresh and
          // persist rotated refresh token.
          transport.expireAllAccessTokens();
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          expect(find.text('Driver Workspace'), findsOneWidget);
          final rotatedStored = await storage.readSession();
          expect(rotatedStored, isNotNull);
          expect(
            rotatedStored!.refreshToken,
            isNot(firstStored!.refreshToken),
          );

          // Simulate presenting the already-rotated refresh token again ->
          // triggers reuse revocation of the entire token family and clears
          // local session with a clear notice.
          await storage.writeSession(firstStored);
          transport.expireAllAccessTokens();
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(find.textContaining('revoked'), findsOneWidget);
          expect(await storage.readSession(), isNull);

          // Sign in again, then expire both access and refresh tokens; reload
          // clears local storage and shows clear expired-session feedback.
          await _submitLogin(
            tester,
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
          );
          expect(find.text('Driver Workspace'), findsOneWidget);

          transport
            ..expireAllAccessTokens()
            ..expireAllRefreshTokens();
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(
            find.textContaining('session has expired'),
            findsOneWidget,
          );
          expect(await storage.readSession(), isNull);

          // Sign back in, then deactivate the Staff Member -> reload rejects
          // session and shows deactivated notice.
          await _submitLogin(
            tester,
            email: 'maya@shellysbistro.local',
            password: 'driver-password',
          );
          expect(find.text('Driver Workspace'), findsOneWidget);

          transport.markStaffMemberDeactivated(_driverStaff.id);
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
          expect(find.textContaining('deactivated'), findsOneWidget);
          expect(await storage.readSession(), isNull);
        },
      );

      testWidgets(
        'renders Web sidebar, Tablet rail/top bar, and Mobile bottom '
        'navigation with seamless multi-role switching',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(
              _multiRoleKitchenStaff,
              password: 'sam-password',
            )
            ..registerStaffMember(
              _managerDriverStaff,
              password: 'jordan-password',
            );

          // 1. Web viewport (1280x800): sidebar navigation with Cook + Packager
          final webStorage = InMemorySessionStorage();
          final webHarness = AppTestHarness(
            transport: transport,
            sessionStorage: webStorage,
          );
          await webHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _submitLogin(
            tester,
            email: 'sam@shellysbistro.local',
            password: 'sam-password',
          );

          final multiRoleDrawer = find.byType(NavigationDrawer);
          expect(multiRoleDrawer, findsOneWidget);
          expect(find.byType(NavigationRail), findsNothing);
          expect(find.byType(NavigationBar), findsNothing);
          expect(find.text('Kitchen Workspace'), findsOneWidget);
          expect(
            find.descendant(of: multiRoleDrawer, matching: find.text('Driver')),
            findsNothing,
          );
          expect(
            find.descendant(
              of: multiRoleDrawer,
              matching: find.text('Manager/Admin'),
            ),
            findsNothing,
          );

          // Switch seamlessly from Kitchen to Packaging on Web sidebar.
          await tester.tap(find.text('Packaging'));
          await tester.pumpAndSettle();
          expect(find.text('Packaging Workspace'), findsOneWidget);

          // 2. Tablet viewport (800x1024): rail/top bar with same persisted
          // multi-role session.
          await webHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          expect(find.byType(NavigationRail), findsOneWidget);
          expect(find.byType(NavigationBar), findsNothing);
          expect(find.text('Kitchen Workspace'), findsOneWidget);

          await tester.tap(find.text('Packaging'));
          await tester.pumpAndSettle();
          expect(find.text('Packaging Workspace'), findsOneWidget);

          // 3. Mobile viewport (390x844): bottom navigation with Manager +
          // Driver switching seamlessly.
          final mobileStorage = InMemorySessionStorage();
          final mobileHarness = AppTestHarness(
            transport: transport,
            sessionStorage: mobileStorage,
          );
          await mobileHarness.pumpApp(
            tester,
            viewportSize: const Size(390, 844),
          );
          await tester.pumpAndSettle();
          await _submitLogin(
            tester,
            email: 'jordan@shellysbistro.local',
            password: 'jordan-password',
          );

          final mobileNavBar = find.byType(NavigationBar);
          expect(mobileNavBar, findsOneWidget);
          expect(find.byType(NavigationRail), findsNothing);
          expect(find.text('Driver Workspace'), findsOneWidget);
          expect(
            find.descendant(of: mobileNavBar, matching: find.text('Kitchen')),
            findsNothing,
          );
          expect(
            find.descendant(of: mobileNavBar, matching: find.text('Packaging')),
            findsNothing,
          );

          await tester.tap(find.text('Manager/Admin'));
          await tester.pumpAndSettle();
          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
        },
      );
    },
  );
}
