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
    timestampUtc: DateTime.utc(2026, 7, 6, 14),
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

const StaffMemberProfile _managerStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Jordan Manager',
  email: 'manager@shellysbistro.local',
  roles: <StaffRole>[StaffRole.manager],
  isActive: true,
);

const StaffMemberProfile _multiRoleStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Sam Multi',
  email: 'sam@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook, StaffRole.packager],
  isActive: true,
);

Future<InMemorySessionStorage> _loggedInStorage(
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
  group(
    'Live Checklists board, ad-hoc runs, WebSocket updates & Manager date '
    'browsing (Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Manager views live status chips, progress, due times, receives live '
        'WebSocket overdue and run_created updates, and browses prior business '
        'days read-only',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );

          final openingTemplate = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Opening Kitchen',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Turn on ovens',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Walk-in cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                ),
              ],
            ),
          );

          final packagingTemplate = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Catering Pack Prep',
              assignedRoles: <StaffRole>[StaffRole.packager],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '09:00',
              dueTime: '11:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Stock insulated totes',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final closingTemplate = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Midday Sanitation',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Replace sanitizer buckets',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final openRun = transport.seedChecklistRun(
            template: openingTemplate,
            dueAtUtc: DateTime.utc(2026, 7, 6, 15),
            resolvedRequiredItemsCount: 1,
          );
          final completedRun = transport.seedChecklistRun(
            template: packagingTemplate,
            status: ChecklistRunStatus.completed,
            dueAtUtc: DateTime.utc(2026, 7, 6, 16),
            resolvedRequiredItemsCount: 1,
          );
          final completedLateRun = transport.seedChecklistRun(
            template: closingTemplate,
            runType: ChecklistRunType.adHoc,
            status: ChecklistRunStatus.completedLate,
            dueAtUtc: DateTime.utc(2026, 7, 6, 14, 30),
            resolvedRequiredItemsCount: 1,
          );

          // Prior business day run (2026-07-05)
          transport.seedChecklistRun(
            template: openingTemplate,
            scheduledDate: '2026-07-05',
            status: ChecklistRunStatus.completed,
            dueAtUtc: DateTime.utc(2026, 7, 5, 15),
            resolvedRequiredItemsCount: 2,
          );

          final managerStorage = await _loggedInStorage(
            transport,
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: managerStorage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Navigate to the Checklists tab in Manager/Admin workspace.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_checklists')),
          );
          await tester.pumpAndSettle();

          // Defaults to Today (2026-07-06) with all status chips & progress.
          expect(find.text('Checklist Runs'), findsOneWidget);
          expect(
            find.byKey(const Key('checklists_selected_date_label')),
            findsOneWidget,
          );
          expect(find.text('Today • 2026-07-06'), findsOneWidget);
          expect(
            find.byKey(Key('checklist_run_due_${openRun.run.id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('checklists_prior_day_banner')),
            findsNothing,
          );

          expect(
            find.descendant(
              of: find.byKey(Key('checklist_run_status_${openRun.run.id}')),
              matching: find.text('Open'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(Key('checklist_run_card_${openRun.run.id}')),
              matching: find.textContaining('1 / 2'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(
                Key('checklist_run_status_${completedRun.run.id}'),
              ),
              matching: find.text('Completed'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(
                Key('checklist_run_status_${completedLateRun.run.id}'),
              ),
              matching: find.text('Completed Late'),
            ),
            findsOneWidget,
          );

          // Live WebSocket overdue transition refreshes the board without
          // manual reload.
          transport.markChecklistRunOverdue(openRun.run.id);
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(Key('checklist_run_status_${openRun.run.id}')),
              matching: find.text('Overdue'),
            ),
            findsOneWidget,
          );

          // Live WebSocket run_created event adds a new run automatically.
          final liveNewRun = transport.seedChecklistRun(
            template: closingTemplate,
            runType: ChecklistRunType.adHoc,
            broadcast: true,
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('checklist_run_card_${liveNewRun.run.id}')),
            findsOneWidget,
          );

          // Browse to previous business day (2026-07-05) -> read-only banner
          // shown and ad-hoc start disabled/hidden.
          await tester.tap(
            find.byKey(const Key('checklists_prev_date_button')),
          );
          await tester.pumpAndSettle();

          expect(find.text('2026-07-05'), findsOneWidget);
          expect(
            find.byKey(const Key('checklists_prior_day_banner')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('start_adhoc_run_button')),
            findsNothing,
          );
          expect(find.text('Opening Kitchen'), findsOneWidget);
          expect(find.text('Catering Pack Prep'), findsNothing);

          // Tap Today button to jump back to Today (2026-07-06).
          await tester.tap(find.byKey(const Key('checklists_today_button')));
          await tester.pumpAndSettle();

          expect(find.text('Today • 2026-07-06'), findsOneWidget);
          expect(
            find.byKey(const Key('checklists_prior_day_banner')),
            findsNothing,
          );
          expect(
            find.byKey(const Key('start_adhoc_run_button')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'Kitchen and Packaging sections render role-scoped live Checklists '
        'boards, support starting ad-hoc runs, and display snapshotted items '
        'on run selection',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_multiRoleStaff, password: 'sam-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );

          final kitchenTemplate = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Kitchen Line Check',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Verify grill temperature',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 180,
                ),
              ],
            ),
          );

          final packagingTemplate = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Packaging Label Audit',
              assignedRoles: <StaffRole>[StaffRole.packager],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '09:00',
              dueTime: '11:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check allergen stickers',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final kitchenRun = transport.seedChecklistRun(
            template: kitchenTemplate,
            dueAtUtc: DateTime.utc(2026, 7, 6, 15),
          );
          transport.seedChecklistRun(
            template: packagingTemplate,
            dueAtUtc: DateTime.utc(2026, 7, 6, 16),
          );

          final samStorage = await _loggedInStorage(
            transport,
            email: 'sam@shellysbistro.local',
            password: 'sam-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: samStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(800, 1024));
          await tester.pumpAndSettle();

          // Kitchen section shows Kitchen runs only, not Packaging-only runs.
          expect(find.text('Kitchen Workspace'), findsOneWidget);
          expect(find.text('Kitchen Line Check'), findsOneWidget);
          expect(find.text('Packaging Label Audit'), findsNothing);

          // Start Ad-Hoc Run button meets glove-friendly >= 56px height.
          final startAdHocButton = find.byKey(
            const Key('start_adhoc_run_button'),
          );
          expect(startAdHocButton, findsOneWidget);
          expect(
            tester.getSize(startAdHocButton).height,
            greaterThanOrEqualTo(56),
          );

          // Start an ad-hoc run from Kitchen Line Check template with a 45m
          // optional deadline.
          await tester.tap(startAdHocButton);
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(Key('adhoc_template_option_${kitchenTemplate.id}')),
          );
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('adhoc_due_minutes_field')),
            '45',
          );
          await tester.tap(
            find.byKey(const Key('confirm_start_adhoc_run_button')),
          );
          await tester.pumpAndSettle();

          // Now 2 Kitchen Line Check runs appear (1 Scheduled + 1 Ad-hoc).
          expect(find.text('Kitchen Line Check'), findsNWidgets(2));
          expect(find.text('Ad-hoc'), findsOneWidget);

          // Tap the original Kitchen run card to inspect snapshotted items.
          await tester.tap(
            find.byKey(Key('checklist_run_card_${kitchenRun.run.id}')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Verify grill temperature'), findsOneWidget);
          expect(find.textContaining('≥ 180 °C'), findsOneWidget);

          await tester.tap(find.byKey(const Key('close_run_detail_button')));
          await tester.pumpAndSettle();

          // Switch to Packaging section -> opens on Packaging tab; tap
          // Checklists sub-tab to verify Packaging-only runs.
          await tester.tap(find.text('Packaging'));
          await tester.pumpAndSettle();

          expect(find.text('Packaging Workspace'), findsOneWidget);
          await tester.tap(
            find.byKey(const Key('packaging_tab_checklists')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Packaging Label Audit'), findsOneWidget);
          expect(find.text('Kitchen Line Check'), findsNothing);
        },
      );
    },
  );
}
