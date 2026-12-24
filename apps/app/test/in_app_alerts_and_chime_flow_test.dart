import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 24, 15),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _cookStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Line Cook',
  email: 'cook@restaurant.local',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Delivery Driver',
  email: 'driver@restaurant.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

Future<void> _seedPairedStation(
  InMemoryKitchenHeroTransport transport,
  InMemorySessionStorage storage,
) async {
  transport
    ..registerStaffMember(_adminStaff, password: 'admin-password')
    ..registerStaffMember(_cookStaff, password: 'cook-password', pin: '1234');
  final adminSession = await transport.loginIndividual(
    const IndividualLoginRequest(
      email: 'admin@restaurant.local',
      password: 'admin-password',
    ),
  );
  final station = await transport.createStation(
    accessToken: adminSession.accessToken,
    request: const CreateStationRequest(
      name: 'Main Kitchen',
      defaultView: StationDefaultView.kitchen,
      idleTimeoutSeconds: 90,
    ),
  );
  final code = await transport.generateStationPairingCode(
    accessToken: adminSession.accessToken,
    stationId: station.id,
  );
  final stationSession = await transport.pairStation(
    PairStationRequest(pairingCode: code.pairingCode),
  );
  await storage.writeStationSession(stationSession);
}

void main() {
  group('In-app WebSocket alert banners and audible chime (Seam 2)', () {
    testWidgets(
      'Station defaults chime ON, filters to Kitchen/Packaging alerts, caps '
      'visible banners, excludes routine checkoffs, and supports dismissal',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        );
        final storage = InMemorySessionStorage();
        final chimePlayer = RecordingChimePlayer();
        await _seedPairedStation(transport, storage);

        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
          chimePlayer: chimePlayer,
        );
        await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
        await tester.pumpAndSettle();

        // Station defaults to audible chime ON.
        expect(
          find.byKey(const Key('audible_chime_toggle_button')),
          findsOneWidget,
        );
        expect(find.text('Chime ON'), findsOneWidget);

        // Routine item checkoffs and non-Kitchen/Packaging alerts are ignored.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.checklists,
            eventType: RealtimeEventTypes.checklistItemUpdated,
            payload: const <String, Object?>{
              'runId': 'run-1',
              'itemId': 'item-1',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.packItemUpdated,
            payload: const <String, Object?>{
              'orderId': 'order-1',
              'packItemId': 'pi-1',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: const <String, Object?>{
              'orderNumber': 'ORD-100',
              'componentName': 'Ranch Dressing',
              'varianceType': 'shorted',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVehicleOutOfService,
            payload: const <String, Object?>{
              'vehicleName': 'Delivery Vehicle 1',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: const <String, Object?>{
              'orderId': 'order-1',
              'orderNumber': 'ORD-100',
              'zone': 'hot',
              'action': 'start_prep',
            },
          );
        await tester.pump();

        expect(chimePlayer.playCount, 0);
        expect(find.textContaining('Variance'), findsNothing);
        expect(find.textContaining('Delivery Vehicle 1'), findsNothing);

        // High-priority Kitchen/Packaging event triggers banner + chime.
        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
          payload: const <String, Object?>{
            'orderId': 'order-1',
            'orderNumber': 'ORD-201',
            'clientName': 'Acme Corp',
            'addedCount': 2,
          },
        );
        await tester.pump();

        expect(find.text('Mid-Flight Catering Order Edit'), findsOneWidget);
        expect(find.textContaining('ORD-201'), findsOneWidget);
        expect(chimePlayer.playCount, 1);

        // Second high-priority event within 2s shows banner, but chime is
        // debounced.
        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertKitchenDelayEta,
          payload: const <String, Object?>{
            'orderId': 'order-2',
            'orderNumber': 'ORD-202',
            'zone': 'hot',
            'delayReason': 'Oven backlog',
          },
        );
        await tester.pump();

        expect(find.text('Kitchen Delay ETA'), findsOneWidget);
        expect(find.textContaining('ORD-202'), findsOneWidget);
        expect(chimePlayer.playCount, 1);

        // Verify Station alert banner controls (including Dismiss All) meet
        // glove-friendly touch target sizing (>= 56px).
        expectGloveFriendlyTargets(
          tester,
          find.byKey(const Key('in_app_alert_banner_stack')),
        );
        expect(
          tester
              .getSize(find.byKey(const Key('audible_chime_toggle_button')))
              .height,
          greaterThanOrEqualTo(56),
        );

        // Advance past 2-second debounce and emit Cold/Hot ready signal on both
        // orders & packaging topics (server publishes to both; must deduplicate
        // into a single banner and trigger chime once).
        await tester.pump(const Duration(seconds: 2));
        const readyPayload = <String, Object?>{
          'orderId': 'order-3',
          'orderNumber': 'ORD-203',
          'zone': 'hot',
          'action': 'mark_ready',
          'updatedAtUtc': '2026-12-24T15:05:00Z',
        };
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: readyPayload,
          )
          ..broadcastTopicEvent(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: readyPayload,
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('Hot Food Ready'), findsOneWidget);
        expect(chimePlayer.playCount, 2);

        // Emitting a 4th banner caps visible stack at 3 (oldest dropped).
        await tester.pump(const Duration(seconds: 2));
        transport.broadcastTopicEvent(
          topic: EventTopic.checklists,
          eventType: RealtimeEventTypes.checklistRunOverdue,
          payload: const <String, Object?>{
            'runId': 'run-99',
            'title': 'Opening Temps',
          },
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Overdue Checklist Run'), findsOneWidget);
        expect(find.text('Mid-Flight Catering Order Edit'), findsNothing);
        expect(chimePlayer.playCount, 3);

        // Manual dismissal removes the specific banner immediately.
        await tester.tap(
          find.byTooltip('Dismiss alert').first,
        );
        await tester.pump();
        expect(find.text('Overdue Checklist Run'), findsNothing);
        expect(find.text('Hot Food Ready'), findsOneWidget);

        // Out-of-range checklist measurement also alerts Kitchen/Packaging.
        await tester.pump(const Duration(seconds: 2));
        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertMeasurementOutOfRange,
          payload: const <String, Object?>{
            'runId': 'run-1',
            'runTitle': 'Mid-Day Temps',
            'itemLabel': 'Walk-In Cooler',
            'measurementValue': 12.5,
            'measurementUnit': '°C',
          },
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Out-of-Range Measurement'), findsOneWidget);
        expect(find.textContaining('Walk-In Cooler'), findsOneWidget);
        expect(chimePlayer.playCount, 4);
      },
    );

    testWidgets(
      'Manager/Admin defaults chime OFF, receives all operational escalations, '
      'persists toggle across restarts, and supports Dismiss All',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )..registerStaffMember(_adminStaff, password: 'admin-password');
        final storage = InMemorySessionStorage();
        final session = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'admin@restaurant.local',
            password: 'admin-password',
          ),
        );
        await storage.writeSession(session);

        final chimePlayer = RecordingChimePlayer();
        final prefsStore = InMemoryChimePreferenceStore();

        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
          chimePlayer: chimePlayer,
          chimePreferenceStore: prefsStore,
        );
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        // Individual Manager login defaults to chime OFF.
        expect(find.text('Chime OFF'), findsOneWidget);

        // Kitchen-only ready signal and Driver-only trip assignment are
        // excluded for Manager/Admin banners.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: const <String, Object?>{
              'orderId': 'order-1',
              'orderNumber': 'ORD-301',
              'zone': 'cold',
              'action': 'mark_ready',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.tripCreated,
            payload: const <String, Object?>{
              'tripId': 'trip-1',
              'driverStaffId': '33333333-3333-4333-8333-333333333333',
              'purpose': 'catering_delivery',
            },
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('Cold Food Ready'), findsNothing);
        expect(find.text('New Trip Assigned'), findsNothing);
        expect(chimePlayer.playCount, 0);

        // Manager operational escalations render banners, without chime while
        // OFF.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: const <String, Object?>{
              'orderNumber': 'ORD-301',
              'componentName': 'Caesar Salad',
              'varianceType': 'shorted',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertConditionReportCreated,
            payload: const <String, Object?>{
              'assetName': 'Catering Vehicle 1',
              'severity': 'unsafe_do_not_use',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVehicleOutOfService,
            payload: const <String, Object?>{
              'vehicleName': 'Catering Vehicle 1',
            },
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('New Variance Logged'), findsOneWidget);
        expect(find.text('New Condition Report'), findsOneWidget);
        expect(find.text('Vehicle Out of Service'), findsOneWidget);
        expect(chimePlayer.playCount, 0);

        // Dismiss All clears the stack cleanly.
        await tester.tap(
          find.byKey(const Key('dismiss_all_alert_banners_button')),
        );
        await tester.pump();
        expect(find.text('New Variance Logged'), findsNothing);
        expect(find.text('Vehicle Out of Service'), findsNothing);

        // Toggle chime ON and verify it plays on next high-priority alert.
        await tester.tap(find.byKey(const Key('audible_chime_toggle_button')));
        await tester.pump();
        expect(find.text('Chime ON'), findsOneWidget);

        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
          payload: const <String, Object?>{
            'orderNumber': 'ORD-302',
            'clientName': 'Northwind',
          },
        );
        await tester.pump();
        await tester.pump();
        expect(find.text('Mid-Flight Catering Order Edit'), findsOneWidget);
        expect(chimePlayer.playCount, 1);

        // Restarting the app with the same ChimePreferenceStore preserves ON.
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();
        expect(find.text('Chime ON'), findsOneWidget);
      },
    );

    testWidgets(
      'Driver filters to assigned Trips for self and out_of_service Vehicles, '
      'defaulting chime OFF on mobile',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )..registerStaffMember(_driverStaff, password: 'driver-password');
        final storage = InMemorySessionStorage();
        final session = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'driver@restaurant.local',
            password: 'driver-password',
          ),
        );
        await storage.writeSession(session);

        final chimePlayer = RecordingChimePlayer();
        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
          chimePlayer: chimePlayer,
        );
        await harness.pumpApp(tester, viewportSize: const Size(430, 860));
        await tester.pumpAndSettle();

        // Mobile compact toggle defaults to Chime OFF.
        expect(find.byTooltip('Chime OFF'), findsOneWidget);

        // Kitchen/Manager alerts and Trips assigned to another Driver are
        // excluded.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
            payload: const <String, Object?>{'orderNumber': 'ORD-400'},
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: const <String, Object?>{'orderNumber': 'ORD-400'},
          )
          ..broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.tripCreated,
            payload: const <String, Object?>{
              'tripId': 'trip-other',
              'driverStaffId': '99999999-9999-4999-8999-999999999999',
              'purpose': 'catering_delivery',
            },
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('Mid-Flight Catering Order Edit'), findsNothing);
        expect(find.text('New Variance Logged'), findsNothing);
        expect(find.text('New Trip Assigned'), findsNothing);

        // Trip assigned to this Driver + out_of_service Vehicle alert show up.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.tripCreated,
            payload: <String, Object?>{
              'tripId': 'trip-mine',
              'driverStaffId': _driverStaff.id,
              'purpose': TripPurpose.cateringDelivery.wireValue,
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVehicleOutOfService,
            payload: const <String, Object?>{
              'vehicleName': 'Cargo Vehicle 2',
            },
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('New Trip Assigned'), findsOneWidget);
        expect(find.textContaining('Catering Delivery'), findsOneWidget);
        expect(find.text('Vehicle Out of Service'), findsOneWidget);
        expect(find.textContaining('Cargo Vehicle 2'), findsOneWidget);
        expect(chimePlayer.playCount, 0);
      },
    );

    testWidgets(
      'Silently tolerates Web autoplay rejections before user interaction and '
      'recovers on subsequent alerts',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        );
        final storage = InMemorySessionStorage();
        final chimePlayer = RecordingChimePlayer()
          ..nextError = Exception(
            'NotAllowedError: play() failed because the user did not interact '
            'with the document first.',
          );
        await _seedPairedStation(transport, storage);

        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
          chimePlayer: chimePlayer,
        );
        await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
        await tester.pumpAndSettle();

        // First high-priority alert hits autoplay rejection: banner still
        // displays and no unhandled exception is thrown.
        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertKitchenDelayEta,
          payload: const <String, Object?>{
            'orderNumber': 'ORD-501',
            'zone': 'hot',
            'delayReason': 'Grill backed up',
          },
        );
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Kitchen Delay ETA'), findsOneWidget);
        expect(chimePlayer.playCount, 0);

        // After user interaction unlocks audio and 2-second debounce clears,
        // the next high-priority alert plays cleanly.
        chimePlayer.nextError = null;
        await tester.pump(const Duration(seconds: 2));
        transport.broadcastTopicEvent(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
          payload: const <String, Object?>{
            'orderNumber': 'ORD-502',
          },
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Mid-Flight Catering Order Edit'), findsOneWidget);
        expect(chimePlayer.playCount, 1);
      },
    );

    testWidgets(
      'Multi-Role Staff Member switching AdaptiveShell sections updates '
      'active alert filter',
      (tester) async {
        const multiRoleStaff = StaffMemberProfile(
          id: '44444444-4444-4444-8444-444444444444',
          displayName: 'Chef Manager',
          email: 'chef.manager@restaurant.local',
          roles: <StaffRole>[StaffRole.manager, StaffRole.cook],
          isActive: true,
        );
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )..registerStaffMember(multiRoleStaff, password: 'chef-password');
        final storage = InMemorySessionStorage();
        final session = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'chef.manager@restaurant.local',
            password: 'chef-password',
          ),
        );
        await storage.writeSession(session);

        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
        );
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        // Starts in Kitchen (first section in accessibleSections): Cold Food
        // Ready is visible and Variance is ignored.
        transport
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: const <String, Object?>{
              'orderNumber': 'ORD-600',
              'componentName': 'Rolls',
              'varianceType': 'shorted',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: const <String, Object?>{
              'orderId': 'order-600',
              'orderNumber': 'ORD-600',
              'zone': 'cold',
              'action': 'mark_ready',
            },
          );
        await tester.pump();
        await tester.pump();
        expect(find.text('New Variance Logged'), findsNothing);
        expect(find.text('Cold Food Ready'), findsOneWidget);

        // Switch to Manager / Admin section: Kitchen banner clears, Variance
        // is now accepted, and Cold Food Ready is ignored.
        await tester.tap(find.text(OperationalSection.managerAdmin.label));
        await tester.pumpAndSettle();
        expect(find.text('Cold Food Ready'), findsNothing);

        transport
          ..broadcastTopicEvent(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertVarianceCreated,
            payload: const <String, Object?>{
              'orderNumber': 'ORD-601',
              'componentName': 'Napkins',
              'varianceType': 'waived',
            },
          )
          ..broadcastTopicEvent(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
            payload: const <String, Object?>{
              'orderId': 'order-601',
              'orderNumber': 'ORD-601',
              'zone': 'cold',
              'action': 'mark_ready',
            },
          );
        await tester.pump();
        await tester.pump();

        expect(find.text('New Variance Logged'), findsOneWidget);
        expect(find.text('Cold Food Ready'), findsNothing);
      },
    );

    test(
      'SharedPreferencesChimePreferenceStore persists Station and Individual '
      'modes independently',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final store = SharedPreferencesChimePreferenceStore();

        expect(await store.readChimeEnabled(ChimeSessionMode.station), isNull);
        expect(
          await store.readChimeEnabled(ChimeSessionMode.individual),
          isNull,
        );

        await store.writeChimeEnabled(
          ChimeSessionMode.station,
          enabled: false,
        );
        await store.writeChimeEnabled(
          ChimeSessionMode.individual,
          enabled: true,
        );

        expect(await store.readChimeEnabled(ChimeSessionMode.station), isFalse);
        expect(
          await store.readChimeEnabled(ChimeSessionMode.individual),
          isTrue,
        );
      },
    );

    test(
      'AssetChimePlayer enforces 2-second debounce and silently ignores '
      'autoplay errors',
      () async {
        var calls = 0;
        var shouldFail = true;
        final player = AssetChimePlayer(
          debounceDuration: const Duration(milliseconds: 40),
          playAsset: (assetPath) async {
            expect(assetPath, 'audio/alert_chime.wav');
            calls += 1;
            if (shouldFail) {
              throw Exception('NotAllowedError: autoplay blocked');
            }
          },
        );
        addTearDown(player.dispose);

        // First call throws autoplay error; must be silently ignored.
        await player.play();
        expect(calls, 1);

        // Immediate second call is debounced.
        await player.play();
        expect(calls, 1);

        // After debounce window elapses, next call plays cleanly.
        shouldFail = false;
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await player.play();
        expect(calls, 2);
      },
    );
  });
}
