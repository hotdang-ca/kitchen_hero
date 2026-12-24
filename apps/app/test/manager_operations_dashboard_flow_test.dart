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
    timestampUtc: DateTime.utc(2026, 7, 6, 14),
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

const StaffMemberProfile _managerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Manager',
  email: 'manager@restaurant.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Alex Driver',
  email: 'driver@restaurant.local',
  roles: <StaffRole>[StaffRole.driver],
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

void main() {
  group('Manager Live Operations Dashboard (Seam 2)', () {
    testWidgets(
      'loads live aggregated snapshot on default Dashboard tab, refreshes on '
      'WebSocket events across topics, resolves Variance and unsafe Condition '
      'Report inline (returning Vehicle to Parked), and quick-jumps to '
      'Checklists, Orders, Trips, and Fleet tabs',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )
          ..fakeTodayBistroDate = '2026-07-06'
          ..fakeNowUtc = DateTime.utc(2026, 7, 6, 15)
          ..registerStaffMember(_adminStaff, password: 'admin-password')
          ..registerStaffMember(_managerStaff, password: 'manager-password')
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

        // 1. Seed Checklist Template + Carryover Overdue Run + Today Open Run
        final template = await transport.createChecklistTemplate(
          accessToken: adminSession.accessToken,
          request: const CreateChecklistTemplateRequest(
            title: 'Opening Temps',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Walk-in cooler check',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ),
        );
        final closingTemplate = await transport.createChecklistTemplate(
          accessToken: adminSession.accessToken,
          request: const CreateChecklistTemplateRequest(
            title: 'Yesterday Closing Checklist',
            assignedRoles: <StaffRole>[StaffRole.cook],
            scheduleType: ChecklistScheduleType.adHoc,
            items: <ChecklistTemplateItemInput>[
              ChecklistTemplateItemInput(
                label: 'Sanitize counters',
                itemType: ChecklistItemType.checkbox,
              ),
            ],
          ),
        );
        transport.seedChecklistRun(
          template: closingTemplate,
          scheduledDate: '2026-07-05',
          status: ChecklistRunStatus.overdue,
          dueAtUtc: DateTime.utc(2026, 7, 5, 22),
        );
        await transport.startAdHocChecklistRun(
          token: adminSession.accessToken,
          request: StartAdHocChecklistRunRequest(templateId: template.id),
        );

        // 2. Seed Menu Item + Today Order (with open shorted Variance) +
        //    Tomorrow Order.
        final menuItem = await transport.createMenuItem(
          accessToken: adminSession.accessToken,
          request: const CreateMenuItemRequest(
            name: 'Lunch Box',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Bamboo Forks',
                zone: PackZone.dry,
                prepHorizon: PackPrepHorizon.advance,
                quantityMode: PackQuantityMode.perUnit,
                quantity: 1,
                unitLabel: 'pcs',
              ),
            ],
          ),
        );
        final todayOrder = await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Prairie Law',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 7, 6, 18),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 10),
            ],
          ),
        );
        final withVariance = await transport.resolvePackItem(
          token: adminSession.accessToken,
          orderId: todayOrder.order.id,
          packItemId: todayOrder.packItems.first.id,
          request: const ResolvePackItemRequest(
            status: PackItemStatus.shorted,
            reason: 'Short 2 forks',
          ),
        );
        final openVariance = withVariance.variances.first;

        await transport.createCateringOrder(
          accessToken: adminSession.accessToken,
          request: CreateCateringOrderRequest(
            clientName: 'Tomorrow Catering Co',
            fulfillmentType: FulfillmentType.pickup,
            handoffAtUtc: DateTime.utc(2026, 7, 7, 17),
            lines: <CateringOrderLineInput>[
              CateringOrderLineInput(menuItemId: menuItem.id, quantity: 5),
            ],
          ),
        );

        // 3. Seed Vehicles + unsafe Condition Report + active non-delivery Trip
        final unsafeVehicle = transport.seedVehicle(
          name: 'Catering Sprinter',
          licensePlate: 'MB-404',
          currentOdometer: 45000,
        );
        final activeVehicle = transport.seedVehicle(
          name: 'Backup Cargo',
          licensePlate: 'MB-202',
          currentOdometer: 12000,
        );

        final unsafeReport = await transport.createConditionReport(
          accessToken: driverSession.accessToken,
          request: CreateConditionReportRequest(
            assetId: unsafeVehicle.id,
            severity: ConditionReportSeverity.unsafeDoNotUse,
            description: 'Brake warning light on dash',
          ),
        );

        await transport.startNonDeliveryTrip(
          accessToken: driverSession.accessToken,
          request: StartNonDeliveryTripRequest(
            vehicleId: activeVehicle.id,
            purpose: TripPurpose.supplyRun,
            purposeNote: 'Ice & napkins restock',
            startOdometer: 12000,
            conditionCheck: const TripConditionCheckInput(passed: true),
          ),
        );

        final managerStorage = await _createLoggedInStorage(
          transport,
          email: 'manager@restaurant.local',
          password: 'manager-password',
        );
        final harness = AppTestHarness(
          transport: transport,
          sessionStorage: managerStorage,
        );

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        // Default landing tab is Operations Dashboard and subscribes to all
        // 5 topics.
        expect(find.text('Operations Dashboard'), findsOneWidget);
        expect(
          transport.activeRealtimeSockets.single.subscribedTopics,
          containsAll(EventTopic.values),
        );

        // Checklists section shows carryover overdue + today open run.
        expect(find.text('Yesterday Closing Checklist'), findsOneWidget);
        expect(find.text('Opening Temps'), findsOneWidget);
        expect(find.textContaining('1 Carryover Overdue'), findsOneWidget);

        // Catering pipeline shows Tomorrow Advance Prep count.
        expect(find.textContaining('Tomorrow Advance Prep: 1'), findsOneWidget);

        // Fleet section shows both vehicles + active trip summary.
        expect(find.text('Catering Sprinter'), findsOneWidget);
        expect(find.text('Backup Cargo'), findsOneWidget);
        expect(find.textContaining('Driver: Alex Driver'), findsOneWidget);
        expect(find.textContaining('Supply Run'), findsOneWidget);

        // Attention queue shows both open Condition Report and open Variance.
        expect(find.text('Brake warning light on dash'), findsOneWidget);
        expect(find.textContaining('Short 2 forks'), findsOneWidget);

        // Live WebSocket refresh: add a new Vehicle and emit a trips event.
        transport
          ..seedVehicle(
            name: 'Freshly Added Cargo',
            licensePlate: 'MB-777',
            currentOdometer: 500,
          )
          ..broadcastTopicEvent(
            topic: EventTopic.trips,
            eventType: RealtimeEventTypes.vehicleUpdated,
            payload: const <String, Object?>{},
          );
        await tester.pumpAndSettle();
        expect(find.text('Freshly Added Cargo'), findsOneWidget);

        // Inline Acknowledge & Resolve Variance.
        await tester.ensureVisible(
          find.byKey(Key('dashboard_acknowledge_variance_${openVariance.id}')),
        );
        await tester.tap(
          find.byKey(Key('dashboard_acknowledge_variance_${openVariance.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('dashboard_variance_confirm_button')),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(Key('dashboard_resolve_variance_${openVariance.id}')),
        );
        await tester.tap(
          find.byKey(Key('dashboard_resolve_variance_${openVariance.id}')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('dashboard_variance_note_field')),
          'Replaced with spare forks',
        );
        await tester.tap(
          find.byKey(const Key('dashboard_variance_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Short 2 forks'), findsNothing);

        // Inline Resolve final unsafe Condition Report with default-checked
        // "Return vehicle to Parked" option.
        await tester.ensureVisible(
          find.byKey(Key('dashboard_resolve_report_${unsafeReport.id}')),
        );
        await tester.tap(
          find.byKey(Key('dashboard_resolve_report_${unsafeReport.id}')),
        );
        await tester.pumpAndSettle();

        final returnCheckbox = tester.widget<CheckboxListTile>(
          find.byKey(const Key('dashboard_report_return_to_parked_checkbox')),
        );
        expect(returnCheckbox.value, isTrue);

        await tester.enterText(
          find.byKey(const Key('dashboard_report_resolution_note_field')),
          'Brake pads replaced by mechanic',
        );
        await tester.tap(
          find.byKey(const Key('dashboard_report_resolve_confirm_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Brake warning light on dash'), findsNothing);
        expect(
          find.textContaining('no open Variances or Condition Reports'),
          findsOneWidget,
        );

        // Verify Vehicle returned to Parked!
        final updatedVehicle = await transport.fetchVehicle(
          accessToken: adminSession.accessToken,
          vehicleId: unsafeVehicle.id,
        );
        expect(updatedVehicle.status, VehicleStatus.parked);

        // Quick-jump links switch to Checklists, Orders, Trips, and Fleet tabs.
        await tester.ensureVisible(
          find.byKey(const Key('dashboard_jump_checklists')),
        );
        await tester.tap(find.byKey(const Key('dashboard_jump_checklists')));
        await tester.pumpAndSettle();
        expect(find.text('Checklist Runs'), findsOneWidget);

        await tapManagerAdminTab(tester, ManagerAdminTab.dashboard);
        await tester.ensureVisible(
          find.byKey(const Key('dashboard_jump_orders')),
        );
        await tester.tap(find.byKey(const Key('dashboard_jump_orders')));
        await tester.pumpAndSettle();
        expect(find.text('Catering Orders'), findsOneWidget);

        await tapManagerAdminTab(tester, ManagerAdminTab.dashboard);
        await tester.ensureVisible(
          find.byKey(const Key('dashboard_jump_trips')),
        );
        await tester.tap(find.byKey(const Key('dashboard_jump_trips')));
        await tester.pumpAndSettle();
        expect(find.text('Vehicle Trips'), findsOneWidget);

        await tapManagerAdminTab(tester, ManagerAdminTab.dashboard);
        await tester.ensureVisible(
          find.byKey(const Key('dashboard_jump_fleet')),
        );
        await tester.tap(find.byKey(const Key('dashboard_jump_fleet')));
        await tester.pumpAndSettle();
        expect(find.text('Fleet & Condition Reports'), findsOneWidget);
      },
    );
  });
}
