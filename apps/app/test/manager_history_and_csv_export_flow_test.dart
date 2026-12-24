import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 24, 18),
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

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Alex Driver',
  email: 'driver@restaurant.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

void main() {
  group('Manager History tab & CSV export flow (Seam 2)', () {
    testWidgets(
      'navigates Checklists, Trips & Mileage, and Fulfillment & Variances '
      'sub-views, filters, paginates, exports CSV, and surfaces 422 cap errors',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )
          ..fakeNowUtc = DateTime.utc(2026, 12, 24, 18)
          ..fakeTodayBistroDate = '2026-12-24'
          ..registerStaffMember(_adminStaff, password: 'admin-password')
          ..registerStaffMember(_driverStaff, password: 'driver-password');

        final adminSession = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'admin@restaurant.local',
            password: 'admin-password',
          ),
        );
        final driverSession = await transport.loginIndividual(
          const IndividualLoginRequest(
            email: 'driver@restaurant.local',
            password: 'driver-password',
          ),
        );

        // 1. Seed 52 Checklist Runs (so page 1 has 50 and page 2 has 2).
        final tpl = await transport.createChecklistTemplate(
          accessToken: adminSession.accessToken,
          request: const CreateChecklistTemplateRequest(
            title: 'Opening Check',
            assignedRoles: <StaffRole>[StaffRole.admin],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Verify cooler',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ),
        );
        final specialTpl = await transport.createChecklistTemplate(
          accessToken: adminSession.accessToken,
          request: const CreateChecklistTemplateRequest(
            title: '=Opening Special',
            assignedRoles: <StaffRole>[StaffRole.admin],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Verify cooler',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ),
        );
        for (var i = 0; i < 52; i++) {
          transport.seedChecklistRun(
            template: i == 0 ? specialTpl : tpl,
            scheduledDate: '2026-12-23',
            status: i == 0
                ? ChecklistRunStatus.overdue
                : ChecklistRunStatus.completed,
            dueAtUtc: DateTime.utc(2026, 12, 23, 14),
            completedAtUtc: i == 0 ? null : DateTime.utc(2026, 12, 23, 13, 55),
          );
        }

        // 2. Seed a Vehicle and a parked non-delivery Trip.
        final vehicle = await transport.createVehicle(
          accessToken: adminSession.accessToken,
          request: const CreateVehicleRequest(
            name: 'Catering Vehicle 1',
            licensePlate: 'KTR-100',
            currentOdometer: 10000,
          ),
        );
        final trip = await transport.startNonDeliveryTrip(
          accessToken: driverSession.accessToken,
          request: StartNonDeliveryTripRequest(
            vehicleId: vehicle.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Produce market pickup',
            startOdometer: 10000,
            conditionCheck: const TripConditionCheckInput(passed: true),
          ),
        );
        await transport.parkTrip(
          accessToken: driverSession.accessToken,
          tripId: trip.id,
          request: const ParkTripRequest(
            endOdometer: 10028,
            conditionCheck: TripConditionCheckInput(passed: true),
          ),
        );

        // 3. Seed two Catering Orders (one with a Variance, one clean).
        final menuItem = await transport.createMenuItem(
          accessToken: adminSession.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Sandwich Platter',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Sandwich Box',
                zone: PackZone.cold,
                prepHorizon: PackPrepHorizon.dayOf,
                quantityMode: PackQuantityMode.perUnit,
                quantity: 1,
                unitLabel: 'boxes',
              ),
            ],
          ),
        );
        final orderWithVariance = await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Acme Corp',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 23, 18),
            coldReadyTargetAtUtc: DateTime.utc(2026, 12, 23, 17),
            hotReadyTargetAtUtc: DateTime.utc(2026, 12, 23, 17, 30),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
            ],
          ),
        );
        await transport.resolvePackItem(
          token: adminSession.accessToken,
          orderId: orderWithVariance.order.id,
          packItemId: orderWithVariance.packItems.first.id,
          request: const ResolvePackItemRequest(
            status: PackItemStatus.shorted,
            reason: 'Short 2 boxes',
          ),
        );
        await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Clean Client Co',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 12, 23, 19),
            coldReadyTargetAtUtc: DateTime.utc(2026, 12, 23, 18),
            hotReadyTargetAtUtc: DateTime.utc(2026, 12, 23, 18, 30),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
            ],
          ),
        );

        final storage = InMemorySessionStorage();
        await storage.writeSession(adminSession);
        final csvSaver = RecordingCsvFileSaver();

        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: storage,
          csvFileSaver: csvSaver,
        );
        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        // Navigate to the History tab.
        await tapManagerAdminTab(tester, ManagerAdminTab.history);

        // Checklists sub-view loads page 1 of 52 (50 rows per page).
        expect(find.text('Showing 1–50 of 52 (Page 1)'), findsOneWidget);

        // Advance to Page 2.
        await tester.tap(find.byKey(const Key('history_next_page_button')));
        await tester.pumpAndSettle();
        expect(find.text('Showing 51–52 of 52 (Page 2)'), findsOneWidget);

        // Export CSV for Checklists (all 52 rows, formula-escaped).
        await tester.tap(find.byKey(const Key('history_export_csv_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('history_export_success_banner')),
          findsOneWidget,
        );
        expect(csvSaver.savedExports, hasLength(1));
        expect(csvSaver.savedExports.first.filename, contains('checklists'));
        expect(
          csvSaver.savedExports.first.csvContent,
          contains("'=Opening Special"),
        );

        // Trigger 422 row-limit error and confirm clear UI error banner.
        transport.historyCsvRowLimitOverride = 10;
        await tester.tap(find.byKey(const Key('history_export_csv_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('history_error_banner')), findsOneWidget);
        expect(find.textContaining('10-row limit'), findsOneWidget);
        transport.historyCsvRowLimitOverride = null;

        // Switch to Trips & Mileage sub-view.
        await tester.tap(find.byKey(const Key('history_subview_trips')));
        await tester.pumpAndSettle();
        expect(find.text('Catering Vehicle 1'), findsOneWidget);
        expect(find.text('28 km'), findsOneWidget);

        await tester.tap(find.byKey(const Key('history_export_csv_button')));
        await tester.pumpAndSettle();
        expect(csvSaver.savedExports, hasLength(2));
        expect(csvSaver.savedExports.last.csvContent, contains('28'));

        // Switch to Fulfillment & Variances sub-view and toggle Has Variances
        // Only.
        await tester.tap(find.byKey(const Key('history_subview_fulfillment')));
        await tester.pumpAndSettle();
        expect(find.text('Acme Corp'), findsOneWidget);
        expect(find.text('Clean Client Co'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('history_has_variances_only_toggle')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Acme Corp'), findsOneWidget);
        expect(find.text('Clean Client Co'), findsNothing);

        await tester.tap(find.byKey(const Key('history_export_csv_button')));
        await tester.pumpAndSettle();
        expect(csvSaver.savedExports, hasLength(3));
        expect(csvSaver.savedExports.last.csvContent, contains('Acme Corp'));
        expect(
          csvSaver.savedExports.last.csvContent,
          isNot(contains('Clean Client Co')),
        );
      },
    );
  });
}
