import 'package:flutter/services.dart';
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
    timestampUtc: DateTime.utc(2026, 12, 6, 17),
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

const StaffMemberProfile _samCook = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Cook',
  roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
  isActive: true,
);

const StaffMemberProfile _mayaPrep = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Maya Prep',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _deactivatedStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Former Staff',
  roles: <StaffRole>[StaffRole.cook],
  isActive: false,
);

const StaffMemberProfile _driverNoPin = StaffMemberProfile(
  id: '55555555-5555-4555-8555-555555555555',
  displayName: 'Driver NoPin',
  email: 'driver@shellysbistro.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

Future<InMemorySessionStorage> _createPairedStationStorage(
  InMemoryKitchenHeroTransport transport, {
  required String name,
  StationDefaultView defaultView = StationDefaultView.kitchen,
  int idleTimeoutSeconds = 60,
}) async {
  final adminSession = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@shellysbistro.local',
      password: 'admin-password',
    ),
  );
  final station = await transport.createStation(
    accessToken: adminSession.accessToken,
    request: CreateStationRequest(
      name: name,
      defaultView: defaultView,
      idleTimeoutSeconds: idleTimeoutSeconds,
    ),
  );
  final pairingCode = await transport.generateStationPairingCode(
    accessToken: adminSession.accessToken,
    stationId: station.id,
  );
  final stationSession = await transport.pairStation(
    PairStationRequest(pairingCode: pairingCode.pairingCode),
  );

  final storage = InMemorySessionStorage();
  await storage.writeStationSession(stationSession);
  return storage;
}

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin_key_$digit')));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Station Tap-Avatar & 4-Digit PIN Attribution with Idle Auto-Clear '
    '(Seam 2: in-memory transport fake + fake async clock)',
    () {
      testWidgets(
        'displays active PIN-eligible Staff Member avatars with glove-sized '
        'targets, shows invalid PIN and lockout errors, displays prominent '
        '"Acting as: [Name]" banner, and clears immediately on one-tap '
        '"Done / Switch"',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829')
            ..registerStaffMember(_mayaPrep, pin: '1357')
            ..registerStaffMember(_deactivatedStaff, pin: '9999')
            ..registerStaffMember(_driverNoPin, password: 'driver-password');

          final tabletStorage = await _createPairedStationStorage(
            transport,
            name: 'Main Kitchen',
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
          );
          await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
          await tester.pumpAndSettle();

          // Only active PIN-eligible Staff Members appear as large avatars.
          expect(find.text('Sam Cook'), findsOneWidget);
          expect(find.text('Maya Prep'), findsOneWidget);
          expect(find.text('Former Staff'), findsNothing);
          expect(find.text('Driver NoPin'), findsNothing);
          expect(find.textContaining('Acting as:'), findsNothing);

          final samAvatarFinder =
              find.byKey(Key('station_staff_avatar_${_samCook.id}'));
          final avatarSize = tester.getSize(samAvatarFinder);
          expect(avatarSize.width, greaterThanOrEqualTo(56));
          expect(avatarSize.height, greaterThanOrEqualTo(56));

          // Tap Sam Cook avatar -> 4-digit PIN pad opens with glove-sized keys.
          await tester.tap(samAvatarFinder);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('pin_key_4')), findsOneWidget);
          final keySize = tester.getSize(find.byKey(const Key('pin_key_4')));
          expect(keySize.width, greaterThanOrEqualTo(56));
          expect(keySize.height, greaterThanOrEqualTo(56));

          // Wrong PIN shows clear error feedback and stays unattributed.
          await _enterPin(tester, '0000');
          expect(find.textContaining('Incorrect PIN'), findsOneWidget);
          expect(find.textContaining('Acting as:'), findsNothing);

          // Valid PIN verifies Staff Member and shows prominent
          // "Acting as: Sam Cook" banner with one-tap "Done / Switch" button.
          await _enterPin(tester, '4829');
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);
          final doneSwitchFinder = find.text('Done / Switch');
          expect(doneSwitchFinder, findsOneWidget);
          final doneSwitchButtonSize = tester.getSize(
            find.byKey(const Key('station_done_switch_button')),
          );
          expect(doneSwitchButtonSize.height, greaterThanOrEqualTo(56));

          // One-tap "Done / Switch" immediately clears attribution back to
          // neutral Station avatar selection screen.
          await tester.tap(doneSwitchFinder);
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsNothing);
          expect(find.text('Sam Cook'), findsOneWidget);
          expect(find.text('Maya Prep'), findsOneWidget);

          // Repeated invalid PIN attempts trigger per-Station rate-limit
          // lockout feedback on the tablet.
          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_mayaPrep.id}')),
          );
          await tester.pumpAndSettle();
          for (var i = 0; i < 5; i++) {
            await _enterPin(tester, '0000');
            expect(find.textContaining('Incorrect PIN'), findsOneWidget);
          }
          await _enterPin(tester, '1357');
          expect(
            find.textContaining('Too many failed PIN attempts'),
            findsOneWidget,
          );
          expect(find.textContaining('Acting as:'), findsNothing);
        },
      );

      testWidgets(
        'auto-clears acting attribution after 60 seconds of inactivity using '
        'fake async time and resets the idle timer on pointer and keyboard '
        'interactions',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829');

          final tabletStorage = await _createPairedStationStorage(
            transport,
            name: 'Main Kitchen',
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
          );
          await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
          await tester.pumpAndSettle();

          // Tap Sam Cook and verify 4-digit PIN.
          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // 45 seconds pass -> still active.
          await tester.pump(const Duration(seconds: 45));
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // Pointer interaction inside the workspace resets the 60s timer.
          await tester.tap(find.text('Kitchen Station Workspace'));
          await tester.pump();

          // Another 45 seconds pass (90s since login, 45s since pointer tap)
          // -> still active.
          await tester.pump(const Duration(seconds: 45));
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // Keyboard interaction resets the 60s timer again.
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();

          // 59 seconds after keyboard interaction -> still active.
          await tester.pump(const Duration(seconds: 59));
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // 1 more second reaches 60s of inactivity -> auto-clears back to
          // neutral Station screen.
          await tester.pump(const Duration(seconds: 1));
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsNothing);
          expect(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'respects custom Station idle timeout (e.g., 90 seconds) before '
        'auto-clearing acting attribution',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829');

          final tabletStorage = await _createPairedStationStorage(
            transport,
            name: 'Packaging Station',
            defaultView: StationDefaultView.packaging,
            idleTimeoutSeconds: 90,
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
          );
          await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // At 60 seconds, custom 90s Station is still active.
          await tester.pump(const Duration(seconds: 60));
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // At 90 seconds, acting attribution auto-clears cleanly.
          await tester.pump(const Duration(seconds: 30));
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsNothing);
          expect(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
            findsOneWidget,
          );
        },
      );
    },
  );
}
