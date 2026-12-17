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

const StaffMemberProfile _cookAStaff = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Sam Cook',
  email: 'sam@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _cookBStaff = StaffMemberProfile(
  id: '44444444-4444-4444-8444-444444444444',
  displayName: 'Bailey Cook',
  email: 'bailey@shellysbistro.local',
  roles: <StaffRole>[StaffRole.cook],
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
    'Collaborative Checklist Run execution, out-of-range highlights, live '
    'WebSocket sync & Item Audit Log (Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Staff Member checks, logs out-of-range measurement, marks N/A with '
        'required reason, adds notes, unchecks, sees live teammate updates, '
        'and inspects expandable Item Audit Log',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_cookAStaff, password: 'sam-password')
            ..registerStaffMember(_cookBStaff, password: 'bailey-password');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final baileySession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'bailey@shellysbistro.local',
              password: 'bailey-password',
            ),
          );

          final template = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Opening Kitchen Checks',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Sanitize prep tables',
                  itemType: ChecklistItemType.checkbox,
                ),
                ChecklistTemplateItemInput(
                  label: 'Walk-in cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                ),
                ChecklistTemplateItemInput(
                  label: 'Deep fryer filter check',
                  itemType: ChecklistItemType.checkbox,
                  isRequired: false,
                ),
              ],
            ),
          );

          final run = transport.seedChecklistRun(
            template: template,
            dueAtUtc: DateTime.utc(2026, 7, 6, 15),
          );
          final checkboxItem = run.items[0];
          final coolerItem = run.items[1];
          final optionalItem = run.items[2];

          final samStorage = await _loggedInStorage(
            transport,
            email: 'sam@shellysbistro.local',
            password: 'sam-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: samStorage,
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // Open the Checklist Run detail view from the live board.
          await tester.tap(
            find.byKey(Key('checklist_run_card_${run.run.id}')),
          );
          await tester.pumpAndSettle();

          expect(find.text('Opening Kitchen Checks'), findsOneWidget);
          expect(find.text('Sanitize prep tables'), findsOneWidget);
          expect(find.text('Walk-in cooler temp'), findsOneWidget);
          expect(find.textContaining('0–4 °C'), findsOneWidget);

          // Verify glove-friendly >= 56px touch target on primary Check button.
          final checkButton = find.byKey(
            Key('item_check_button_${checkboxItem.id}'),
          );
          expect(checkButton, findsOneWidget);
          expect(tester.getSize(checkButton).height, greaterThanOrEqualTo(56));

          // 1. Check the checkbox item.
          await tester.tap(checkButton);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('item_uncheck_button_${checkboxItem.id}')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(Key('item_attribution_${checkboxItem.id}')),
              matching: find.textContaining('Sam Cook'),
              matchRoot: true,
            ),
            findsOneWidget,
          );

          // 2. Add a note to the checked item.
          await tester.tap(
            find.byKey(Key('item_note_button_${checkboxItem.id}')),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('item_note_dialog_field')),
            'Used fresh quat sanitizer',
          );
          await tester.tap(find.byKey(const Key('item_note_dialog_save')));
          await tester.pumpAndSettle();
          expect(
            find.textContaining('Used fresh quat sanitizer'),
            findsOneWidget,
          );

          // 3. Log an OUT-OF-RANGE measurement (9°C on 0–4°C cooler).
          final measureField = find.byKey(
            Key('item_measure_field_${coolerItem.id}'),
          );
          final measureSaveBtn = find.byKey(
            Key('item_measure_save_button_${coolerItem.id}'),
          );
          expect(
            tester.getSize(measureSaveBtn).height,
            greaterThanOrEqualTo(56),
          );

          await tester.enterText(measureField, '9');
          await tester.tap(measureSaveBtn);
          await tester.pumpAndSettle();

          // Out-of-range highlight badge is shown AND run auto-completes!
          expect(
            find.byKey(Key('item_out_of_range_badge_${coolerItem.id}')),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('run_detail_status_chip')),
              matching: find.text('Completed'),
            ),
            findsOneWidget,
          );

          // 4. Mark optional item N/A: empty reason rejected, valid reason saved
          final naBtn = find.byKey(Key('item_na_button_${optionalItem.id}'));
          await tester.ensureVisible(naBtn);
          await tester.tap(naBtn);
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('item_na_confirm_button')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('item_na_error')), findsOneWidget);

          await tester.enterText(
            find.byKey(const Key('item_na_reason_field')),
            'Fryer scheduled for evening service only',
          );
          await tester.tap(find.byKey(const Key('item_na_confirm_button')));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('Fryer scheduled for evening service only'),
            findsOneWidget,
          );

          // 5. Uncheck the first required item -> run reopens to Open!
          final uncheckBtn = find.byKey(
            Key('item_uncheck_button_${checkboxItem.id}'),
          );
          await tester.ensureVisible(uncheckBtn);
          await tester.tap(uncheckBtn);
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(const Key('run_detail_status_chip')),
              matching: find.text('Open'),
            ),
            findsOneWidget,
          );

          // 6. Teammate Bailey Cook checks item 1 remotely -> live WebSocket
          //    updates Sam's open run detail view without manual refresh!
          await transport.updateChecklistRunItem(
            token: baileySession.accessToken,
            runId: run.run.id,
            itemId: checkboxItem.id,
            request: const UpdateChecklistRunItemRequest(
              state: ChecklistRunItemState.checked,
              note: 'Re-sanitized by Bailey',
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(const Key('run_detail_status_chip')),
              matching: find.text('Completed'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(Key('item_attribution_${checkboxItem.id}')),
              matching: find.textContaining('Bailey Cook'),
              matchRoot: true,
            ),
            findsOneWidget,
          );

          // 7. Expand the Item Audit Log panel and verify chronological entries
          final auditToggle = find.byKey(const Key('item_audit_log_toggle'));
          await tester.ensureVisible(auditToggle);
          expect(tester.getSize(auditToggle).height, greaterThanOrEqualTo(56));
          await tester.tap(auditToggle);
          await tester.pumpAndSettle();

          expect(find.textContaining('Sam Cook'), findsWidgets);
          expect(find.textContaining('Bailey Cook'), findsWidgets);
          expect(find.textContaining('9 °C'), findsWidgets);
          expect(
            find.textContaining('Fryer scheduled for evening service only'),
            findsWidgets,
          );
          expect(
            find.textContaining('Re-sanitized by Bailey'),
            findsWidgets,
          );
        },
      );

      testWidgets(
        'Manager inspecting a prior business day completed run sees read-only '
        'banner, disabled mutation controls, and expandable Item Audit Log',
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

          final template = await transport.createChecklistTemplate(
            accessToken: adminSession.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Closing Kitchen',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '18:00',
              dueTime: '22:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Lock walk-in cooler',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final priorRun = transport.seedChecklistRun(
            template: template,
            scheduledDate: '2026-07-05',
            status: ChecklistRunStatus.completed,
            dueAtUtc: DateTime.utc(2026, 7, 6, 3),
            resolvedRequiredItemsCount: 1,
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

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // Open the Checklists tab in Manager/Admin workspace.
          await tester.tap(
            find.byKey(const Key('manager_admin_tab_checklists')),
          );
          await tester.pumpAndSettle();

          // Navigate to yesterday (2026-07-05)
          await tester.tap(
            find.byKey(const Key('checklists_prev_date_button')),
          );
          await tester.pumpAndSettle();

          // Open the prior-day completed run
          await tester.tap(
            find.byKey(Key('checklist_run_card_${priorRun.run.id}')),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('run_detail_prior_day_banner')),
            findsOneWidget,
          );
          expect(find.text('Lock walk-in cooler'), findsOneWidget);

          // Mutation buttons are hidden/locked on prior-day completed run
          expect(
            find.byKey(Key('item_uncheck_button_${priorRun.items.first.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('item_na_button_${priorRun.items.first.id}')),
            findsNothing,
          );

          // Expandable Item Audit Log is still accessible read-only
          final auditToggle = find.byKey(const Key('item_audit_log_toggle'));
          expect(auditToggle, findsOneWidget);
          await tester.tap(auditToggle);
          await tester.pumpAndSettle();
          expect(
            find.textContaining('No audit events recorded'),
            findsOneWidget,
          );
        },
      );
    },
  );
}
