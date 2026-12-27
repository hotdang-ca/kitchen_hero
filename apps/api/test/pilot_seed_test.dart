import 'dart:convert';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    await harness.resetState();
  });

  test(
    'PilotSeedService creates starter records cleanly without extra Staff '
    'Members and is strictly idempotent across repeated runs',
    () async {
      final config = harness.dependencies.config;
      final service = PilotSeedService(
        pool: harness.dependencies.pool,
        config: config,
        clock: harness.clock.nowUtc,
      );

      final first = await service.run();
      expect(first.stationsCreated, equals(2));
      expect(first.stationsExisting, equals(0));
      expect(first.templatesCreated, equals(3));
      expect(first.templatesExisting, equals(0));
      expect(first.menuItemsCreated, equals(3));
      expect(first.menuItemsExisting, equals(0));
      expect(first.vehiclesCreated, equals(1));
      expect(first.vehiclesExisting, equals(0));

      // Second run must be strictly idempotent.
      final second = await service.run();
      expect(second.stationsCreated, equals(0));
      expect(second.stationsExisting, equals(2));
      expect(second.templatesCreated, equals(0));
      expect(second.templatesExisting, equals(3));
      expect(second.menuItemsCreated, equals(0));
      expect(second.menuItemsExisting, equals(3));
      expect(second.vehiclesCreated, equals(0));
      expect(second.vehiclesExisting, equals(1));

      // Verify seeded records through the live HTTP API as bootstrap Admin.
      final loginResponse = await harness.httpClient.post(
        harness.uri(authLoginPath),
        headers: const <String, String>{'content-type': 'application/json'},
        body: jsonEncode(
          IndividualLoginRequest(
            email: config.auth.bootstrapAdminEmail,
            password: config.auth.bootstrapAdminPassword,
          ).toJson(),
        ),
      );
      expect(loginResponse.statusCode, equals(200));
      final authSession = AuthSession.fromJson(
        Map<String, Object?>.from(
          jsonDecode(loginResponse.body) as Map<Object?, Object?>,
        ),
      );
      final authHeaders = <String, String>{
        'authorization': 'Bearer ${authSession.accessToken}',
      };

      // Only the bootstrap Admin should exist — zero seeded Staff Member
      // passwords or PINs.
      final staffResponse = await harness.httpClient.get(
        harness.uri(adminStaffPath),
        headers: authHeaders,
      );
      expect(staffResponse.statusCode, equals(200));
      final staffList = StaffMemberListResponse.fromJson(
        Map<String, Object?>.from(
          jsonDecode(staffResponse.body) as Map<Object?, Object?>,
        ),
      ).staffMembers;
      expect(staffList, hasLength(1));
      expect(
        staffList.single.email,
        equals(config.auth.bootstrapAdminEmail.toLowerCase()),
      );

      // Starter Stations: Main Kitchen & Packaging Station.
      final stationsResponse = await harness.httpClient.get(
        harness.uri(adminStationsPath),
        headers: authHeaders,
      );
      expect(stationsResponse.statusCode, equals(200));
      final stations = StationListResponse.fromJson(
        Map<String, Object?>.from(
          jsonDecode(stationsResponse.body) as Map<Object?, Object?>,
        ),
      ).stations;
      expect(
        stations.map((s) => s.name),
        unorderedEquals(<String>['Main Kitchen', 'Packaging Station']),
      );

      // Starter Checklist Templates: Opening, Mid-Day Temp Log, Closing.
      final templatesResponse = await harness.httpClient.get(
        harness.uri(checklistTemplatesPath),
        headers: authHeaders,
      );
      expect(templatesResponse.statusCode, equals(200));
      final templates = ChecklistTemplateListResponse.fromJson(
        Map<String, Object?>.from(
          jsonDecode(templatesResponse.body) as Map<Object?, Object?>,
        ),
      ).templates;
      expect(
        templates.map((t) => t.title),
        unorderedEquals(<String>[
          'Opening Checklist',
          'Mid-Day Temp Log',
          'Closing Checklist',
        ]),
      );
      final midDay = templates.singleWhere(
        (t) => t.title == 'Mid-Day Temp Log',
      );
      expect(
        midDay.items.any((i) => i.itemType == ChecklistItemType.measurement),
        isTrue,
      );

      // Starter Menu Items & Pack Rules covering all zones and prep horizons.
      final menuResponse = await harness.httpClient.get(
        harness.uri(menuItemsPath),
        headers: authHeaders,
      );
      expect(menuResponse.statusCode, equals(200));
      final menuItems = MenuItemListResponse.fromJson(
        Map<String, Object?>.from(
          jsonDecode(menuResponse.body) as Map<Object?, Object?>,
        ),
      ).menuItems;
      expect(menuItems, hasLength(3));
      final allRules = menuItems.expand((m) => m.packRules).toList();
      expect(
        allRules.map((r) => r.zone).toSet(),
        containsAll(PackZone.values),
      );
      expect(
        allRules.map((r) => r.prepHorizon).toSet(),
        containsAll(PackPrepHorizon.values),
      );

      // Initial Vehicle.
      final vehiclesResponse = await harness.httpClient.get(
        harness.uri(vehiclesPath),
        headers: authHeaders,
      );
      expect(vehiclesResponse.statusCode, equals(200));
      final vehicles = VehicleListResponse.fromJson(
        Map<String, Object?>.from(
          jsonDecode(vehiclesResponse.body) as Map<Object?, Object?>,
        ),
      ).vehicles;
      expect(vehicles, hasLength(1));
      expect(vehicles.single.name, equals('Catering Van #1'));
      expect(vehicles.single.status, equals(VehicleStatus.parked));
    },
  );
}
