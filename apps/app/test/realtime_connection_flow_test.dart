import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: "Shelly's Indigenous Bistro",
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 9, 18),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@shellysbistro.local',
  roles: <StaffRole>[StaffRole.admin, StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Driver',
  email: 'driver@shellysbistro.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

const StaffMemberProfile _packagerStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Alex Packager',
  email: 'packager@shellysbistro.local',
  roles: <StaffRole>[StaffRole.packager],
  isActive: true,
);

const StaffMemberProfile _cookStaff = StaffMemberProfile(
  id: '55555555-5555-4555-8555-555555555555',
  displayName: 'Morgan Cook',
  email: 'cook@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _samCook = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Sam Cook',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

Future<InMemorySessionStorage> _createLoggedInStorage(
  InMemoryKitchenHeroTransport transport, {
  required String email,
  required String password,
}) async {
  final session = await transport.loginIndividual(
    IndividualLoginRequest(email: email, password: password),
  );
  final storage = InMemorySessionStorage();
  await storage.writeSession(session);
  return storage;
}

Future<InMemorySessionStorage> _createPairedStationStorage(
  InMemoryKitchenHeroTransport transport, {
  required String name,
  StationDefaultView defaultView = StationDefaultView.kitchen,
}) async {
  final adminSession = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@shellysbistro.local',
      password: 'admin-password',
    ),
  );
  final station = await transport.createStation(
    accessToken: adminSession.accessToken,
    request: CreateStationRequest(name: name, defaultView: defaultView),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminSession.accessToken,
    stationId: station.id,
  );
  final stationSession = await transport.pairStation(
    PairStationRequest(pairingCode: code.pairingCode),
  );
  final storage = InMemorySessionStorage();
  await storage.writeStationSession(stationSession);
  return storage;
}

void main() {
  group(
    'WebSocket Connection Status & Reconnect Flow '
    '(Seam 2: in-memory transport fake + fake async clock)',
    () {
      testWidgets(
        'shows Connected indicator in Web, Tablet, and Mobile individual '
        'shells, transitions through Reconnecting with exponential backoff '
        'after disconnects, re-subscribes active topics, and reflects '
        'Disconnected state',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final storage = await _createLoggedInStorage(
            transport,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );
          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Web shell shows Connected indicator and subscribes to topics.
          final indicatorFinder =
              find.byKey(const Key('connection_status_indicator'));
          expect(indicatorFinder, findsOneWidget);
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(EventTopic.values.toSet()),
          );

          // Deliver a live domain event through RealtimeConnectionScope.
          final realtimeController = tester
              .widget<RealtimeConnectionScope>(
                find.byType(RealtimeConnectionScope),
              )
              .notifier!;
          final receivedEvents = <RealtimeEventEnvelope>[];
          final eventSub = realtimeController.events.listen(receivedEvents.add);

          final sampleEvent = RealtimeEventEnvelope(
            id: 'evt-live-1',
            topic: EventTopic.alerts,
            eventType: 'checklist.overdue',
            timestampUtc: DateTime.utc(2026, 12, 9, 18, 5),
            payload: const <String, Object?>{'runId': 'run-42'},
          );
          transport.broadcastRealtimeEvent(sampleEvent);
          await tester.pump();
          expect(receivedEvents, equals(<RealtimeEventEnvelope>[sampleEvent]));
          unawaited(eventSub.cancel());

          // Simulate transient outage: socket drops and server refuses
          // reconnect attempts temporarily so exponential backoff steps
          // 1s -> 2s -> 4s cleanly.
          transport.failRealtimeConnect = true;
          final connectsBeforeDrop = transport.realtimeConnectCount;
          transport.simulateRealtimeDisconnectAll();
          await tester.pump();

          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Reconnecting'),
            ),
            findsOneWidget,
          );

          // Before 1s delay -> no retry yet.
          await tester.pump(const Duration(milliseconds: 900));
          expect(transport.realtimeConnectCount, connectsBeforeDrop);

          // At 1s -> attempt 1 fails -> schedules 2s delay.
          await tester.pump(const Duration(milliseconds: 100));
          expect(transport.realtimeConnectCount, connectsBeforeDrop + 1);
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Reconnecting'),
            ),
            findsOneWidget,
          );

          // At +1.9s -> still waiting for 2s backoff.
          await tester.pump(const Duration(milliseconds: 1900));
          expect(transport.realtimeConnectCount, connectsBeforeDrop + 1);

          // At +2.0s -> attempt 2 fails -> schedules 4s delay.
          await tester.pump(const Duration(milliseconds: 100));
          expect(transport.realtimeConnectCount, connectsBeforeDrop + 2);

          // Server recovers before 4s timer fires.
          transport.failRealtimeConnect = false;
          await tester.pump(const Duration(milliseconds: 3900));
          expect(transport.realtimeConnectCount, connectsBeforeDrop + 2);

          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump();
          expect(transport.realtimeConnectCount, connectsBeforeDrop + 3);

          // Back to Connected and active topics were automatically
          // re-subscribed on the fresh socket!
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(EventTopic.values.toSet()),
          );

          // Explicit disconnect transitions indicator to Disconnected cleanly.
          unawaited(realtimeController.disconnect());
          await tester.pump();
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Disconnected'),
            ),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'renders connection indicator cleanly on Tablet (800x600) and '
        'Mobile (390x844) Driver shells without layout overflow',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_driverStaff, password: 'driver-password');

          final storage = await _createLoggedInStorage(
            transport,
            email: 'driver@shellysbistro.local',
            password: 'driver-password',
          );

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          // Tablet layout.
          await harness.pumpApp(tester, viewportSize: const Size(800, 600));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('connection_status_indicator')),
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.trips,
              EventTopic.alerts,
            }),
          );

          // Mobile phone layout.
          await harness.pumpApp(tester, viewportSize: const Size(390, 844));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const Key('connection_status_indicator')),
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'connects paired Station shell with Station device token, shows '
        'Connected -> Reconnecting -> Connected across drops, re-subscribes '
        'Station topics, and stays visible during PIN acting mode',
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

          final indicatorFinder =
              find.byKey(const Key('connection_status_indicator'));
          expect(indicatorFinder, findsOneWidget);
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.alerts,
            }),
          );

          // Enter PIN acting mode -> indicator remains visible and Connected.
          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          for (final digit in <String>['4', '8', '2', '9']) {
            await tester.tap(find.byKey(Key('pin_key_$digit')));
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );

          // Simulate brief kitchen Wi-Fi drop -> Reconnecting -> reconnects
          // after 1s and re-subscribes to Kitchen Station topics.
          transport.simulateRealtimeDisconnectAll();
          await tester.pump();
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Reconnecting'),
            ),
            findsOneWidget,
          );

          await tester.pump(const Duration(seconds: 1));
          await tester.pump();
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.alerts,
            }),
          );

          // Heartbeat timer fires at 25s and sends PingMessage.
          await tester.pump(const Duration(seconds: 25));
          expect(
            transport.activeRealtimeSockets.single.sentMessages
                .whereType<PingMessage>(),
            isNotEmpty,
          );

          // If server stops answering heartbeats, heartbeat timeout (10s)
          // triggers automatic reconnect.
          transport.respondToRealtimePings = false;
          transport.activeRealtimeSockets.single.respondToPings = false;
          final connectsBeforeTimeout = transport.realtimeConnectCount;
          await tester.pump(const Duration(seconds: 25));
          await tester.pump(const Duration(seconds: 10));
          await tester.pump();
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Reconnecting'),
            ),
            findsOneWidget,
          );

          transport.respondToRealtimePings = true;
          await tester.pump(const Duration(seconds: 1));
          await tester.pump();
          expect(transport.realtimeConnectCount, connectsBeforeTimeout + 1);
          expect(
            find.descendant(
              of: indicatorFinder,
              matching: find.text('Connected'),
            ),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'subscribes individual Kitchen sessions to orders, packaging, and '
        'alerts alongside checklists',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(
              _cookStaff,
              password: 'cook-password',
            );

          final cookStorage = await _createLoggedInStorage(
            transport,
            email: 'cook@shellysbistro.local',
            password: 'cook-password',
          );
          final cookHarness = AppTestHarness(
            transport: transport,
            sessionStorage: cookStorage,
          );
          await cookHarness.pumpApp(tester);
          await tester.pumpAndSettle();

          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.alerts,
            }),
          );
        },
      );

      testWidgets(
        'subscribes individual Packaging sessions to trips alongside '
        'checklists, orders, packaging, and alerts',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(
              _packagerStaff,
              password: 'packager-password',
            );

          final packagerStorage = await _createLoggedInStorage(
            transport,
            email: 'packager@shellysbistro.local',
            password: 'packager-password',
          );
          final packagerHarness = AppTestHarness(
            transport: transport,
            sessionStorage: packagerStorage,
          );
          await packagerHarness.pumpApp(tester);
          await tester.pumpAndSettle();

          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.trips,
              EventTopic.alerts,
            }),
          );
        },
      );

      testWidgets(
        'subscribes paired Packaging Stations to trips alongside checklists, '
        'orders, packaging, and alerts',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829');

          final packagingStationStorage = await _createPairedStationStorage(
            transport,
            name: 'Packaging Counter',
            defaultView: StationDefaultView.packaging,
          );
          final stationHarness = AppTestHarness(
            transport: transport,
            sessionStorage: packagingStationStorage,
          );
          await stationHarness.pumpApp(
            tester,
            viewportSize: const Size(1024, 768),
          );
          await tester.pumpAndSettle();

          expect(transport.activeRealtimeSockets, hasLength(1));
          expect(
            transport.activeRealtimeSockets.single.subscribedTopics,
            equals(const <EventTopic>{
              EventTopic.checklists,
              EventTopic.orders,
              EventTopic.packaging,
              EventTopic.trips,
              EventTopic.alerts,
            }),
          );
        },
      );
    },
  );
}
