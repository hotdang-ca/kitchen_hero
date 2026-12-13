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

Future<void> _signInAdmin(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('login_email_field')),
    'admin@shellysbistro.local',
  );
  await tester.enterText(
    find.byKey(const Key('login_password_field')),
    'admin-password',
  );
  await tester.tap(find.byKey(const Key('login_submit_button')));
  await tester.pumpAndSettle();
}

Future<void> _openStationsTab(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('manager_admin_tab_stations')));
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Station Provisioning & Shared Tablet Pairing '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Admin creates Station and generates pairing code on Manager Web; '
        'Tablet pairs once, survives reload into neutral Station shell, '
        'preserves token across transient outage, and returns to pairing on '
        'revocation',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          // 1. Admin signs into Manager Web and creates "Main Kitchen" Station.
          final adminStorage = InMemorySessionStorage();
          final adminHarness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );
          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _signInAdmin(tester);

          expect(find.text('Manager/Admin Workspace'), findsOneWidget);
          await _openStationsTab(tester);
          expect(find.text('Station Provisioning'), findsOneWidget);

          await tester.enterText(
            find.byKey(const Key('station_name_field')),
            'Main Kitchen',
          );
          await tester.tap(find.byKey(const Key('create_station_button')));
          await tester.pumpAndSettle();

          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.text('Unpaired'), findsOneWidget);

          // Generate and display single-use pairing code.
          await tester.tap(
            find.byKey(const Key('generate_pairing_code_station-1')),
          );
          await tester.pumpAndSettle();

          final pairingCodeWidget = tester.widget<SelectableText>(
            find.byKey(const Key('pairing_code_value_station-1')),
          );
          final generatedCode = pairingCodeWidget.data!;
          expect(generatedCode, isNotEmpty);

          // 2. Shared counter Tablet opens app, switches to Station pairing,
          // sees clear error on bad code, then pairs with generated code.
          final tabletStorage = InMemorySessionStorage();
          final tabletHarness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
          );
          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('open_station_pairing_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Pair Station Tablet'), findsOneWidget);

          // Invalid pairing code shows clear error and does not pair.
          await tester.enterText(
            find.byKey(const Key('station_pairing_code_field')),
            'BAD0-CODE',
          );
          await tester.tap(find.byKey(const Key('station_pair_submit_button')));
          await tester.pumpAndSettle();
          expect(
            find.text('Invalid or already used pairing code.'),
            findsOneWidget,
          );
          expect(await tabletStorage.readStationSession(), isNull);

          // Valid pairing code pairs tablet and opens neutral Station shell.
          await tester.enterText(
            find.byKey(const Key('station_pairing_code_field')),
            generatedCode,
          );
          await tester.tap(find.byKey(const Key('station_pair_submit_button')));
          await tester.pumpAndSettle();

          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.textContaining('Kitchen'), findsWidgets);
          expect(find.textContaining('60s'), findsOneWidget);
          expect(find.text('Manager/Admin Workspace'), findsNothing);
          final storedStation = await tabletStorage.readStationSession();
          expect(storedStation, isNotNull);
          expect(
            storedStation!.deviceToken,
            startsWith(stationDeviceTokenPrefix),
          );

          // 3. Simulating Tablet app restart/reload opens directly into the
          // neutral Station shell without re-pairing.
          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(
            find.byKey(const Key('station_pair_submit_button')),
            findsNothing,
          );

          // 4. Transient network outage preserves stored Station device token
          // and recovers cleanly via Retry Connection once connectivity
          // returns.
          transport.failAuthWithNetworkError = true;
          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('preserved'), findsOneWidget);
          expect(
            find.byKey(const Key('retry_session_connection_button')),
            findsOneWidget,
          );
          expect(await tabletStorage.readStationSession(), isNotNull);

          transport.failAuthWithNetworkError = false;
          await tester.tap(
            find.byKey(const Key('retry_session_connection_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Main Kitchen'), findsOneWidget);

          // 5. Admin revokes the active Station device on Manager Web.
          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _openStationsTab(tester);
          expect(find.text('Main Kitchen'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);

          await tester.tap(find.byKey(const Key('revoke_station_station-1')));
          await tester.pumpAndSettle();
          expect(find.text('Revoked'), findsOneWidget);

          // 6. Tablet gracefully returns to pairing screen and clears revoked
          // device token on reload.
          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          expect(find.text('Pair Station Tablet'), findsOneWidget);
          expect(find.textContaining('revoked'), findsOneWidget);
          expect(await tabletStorage.readStationSession(), isNull);
        },
      );

      testWidgets(
        'expired pairing code shows clear error and newly generated code pairs '
        'a Packaging Station with custom idle timeout',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminStorage = InMemorySessionStorage();
          final adminHarness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );
          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _signInAdmin(tester);
          await _openStationsTab(tester);

          // Create Packaging Station with custom 90s idle timeout.
          await tester.enterText(
            find.byKey(const Key('station_name_field')),
            'Packaging Station',
          );
          await tester.tap(
            find.byKey(const Key('station_view_packaging_option')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('station_idle_timeout_field')),
            '90',
          );
          await tester.tap(find.byKey(const Key('create_station_button')));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('generate_pairing_code_station-1')),
          );
          await tester.pumpAndSettle();
          final expiredCode = tester
              .widget<SelectableText>(
                find.byKey(const Key('pairing_code_value_station-1')),
              )
              .data!;

          // Expire the pairing code before the tablet submits it.
          transport.expireAllPairingCodes();

          final tabletStorage = InMemorySessionStorage();
          final tabletHarness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
          );
          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('open_station_pairing_button')),
          );
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('station_pairing_code_field')),
            expiredCode,
          );
          await tester.tap(find.byKey(const Key('station_pair_submit_button')));
          await tester.pumpAndSettle();
          expect(find.textContaining('expired'), findsOneWidget);
          expect(await tabletStorage.readStationSession(), isNull);

          // Admin generates a fresh code and tablet pairs into Packaging view.
          await adminHarness.pumpApp(tester);
          await tester.pumpAndSettle();
          await _openStationsTab(tester);
          await tester.tap(
            find.byKey(const Key('generate_pairing_code_station-1')),
          );
          await tester.pumpAndSettle();
          final freshCode = tester
              .widget<SelectableText>(
                find.byKey(const Key('pairing_code_value_station-1')),
              )
              .data!;

          await tabletHarness.pumpApp(
            tester,
            viewportSize: const Size(800, 1024),
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('open_station_pairing_button')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('station_pairing_code_field')),
            freshCode,
          );
          await tester.tap(find.byKey(const Key('station_pair_submit_button')));
          await tester.pumpAndSettle();

          expect(find.text('Packaging Station'), findsOneWidget);
          expect(find.textContaining('Packaging'), findsWidgets);
          expect(find.textContaining('90s'), findsOneWidget);
        },
      );
    },
  );
}
