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
    timestampUtc: DateTime.utc(2026, 12, 9, 18),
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

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enterVisibleText(
  WidgetTester tester,
  Finder finder,
  String text,
) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Checklist Template Admin Builder & Manager Read-Only Flow '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'Admin builds a weekly Checklist Template with checkbox and '
        'measurement items, reorders items, bumps version on edit, and '
        'deactivates/reactivates it',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminLogin = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final kitchenStation = await transport.createStation(
            accessToken: adminLogin.accessToken,
            request: const CreateStationRequest(
              name: 'Main Kitchen',
              defaultView: StationDefaultView.kitchen,
            ),
          );

          final storage = InMemorySessionStorage();
          await storage.writeSession(adminLogin);
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          // Open Templates tab.
          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_templates')),
          );
          expect(find.text('Checklist Templates'), findsOneWidget);
          expect(find.textContaining('No Checklist Templates'), findsOneWidget);

          // Open New Template builder.
          await _tapVisible(
            tester,
            find.byKey(const Key('new_template_button')),
          );
          expect(find.text('New Checklist Template'), findsOneWidget);

          // Fill title, description, Roles (Cook is preselected; add Manager).
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_title_field')),
            'Opening Kitchen',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_description_field')),
            'Morning line & cooler safety checks',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('template_role_manager')),
          );

          // Select Default Station: Main Kitchen.
          await _tapVisible(
            tester,
            find.byKey(const Key('template_default_station_dropdown')),
          );
          await tester.tap(find.text('Main Kitchen (Kitchen)').last);
          await tester.pumpAndSettle();

          // Configure Weekly schedule (Mon, Wed, Fri; 06:30 -> 09:00).
          await _tapVisible(
            tester,
            find.byKey(const Key('template_schedule_weekly')),
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_open_time_field')),
            '06:30',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_due_time_field')),
            '09:00',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('template_weekday_1')),
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('template_weekday_3')),
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('template_weekday_5')),
          );

          // Item 0 (checkbox): Sanitize prep tables.
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_label_0')),
            'Sanitize prep tables',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('item_photo_optional_0')),
          );

          // Add Item 1 (two-sided measurement + required photo): Cooler temp.
          await _tapVisible(
            tester,
            find.byKey(const Key('add_measurement_item_button')),
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_label_1')),
            'Walk-in cooler temp',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_unit_1')),
            '°C',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_min_1')),
            '0',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_max_1')),
            '4',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('item_photo_required_1')),
          );

          // Add Item 2 (one-sided measurement >= 60 °C): Hot holding soup.
          await _tapVisible(
            tester,
            find.byKey(const Key('add_measurement_item_button')),
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_label_2')),
            'Hot holding soup',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_unit_2')),
            '°C',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_min_2')),
            '60',
          );

          // Reorder Item 1 (Walk-in cooler temp) up to index 0.
          await _tapVisible(tester, find.byKey(const Key('move_item_up_1')));

          // Save Template.
          await _tapVisible(
            tester,
            find.byKey(const Key('save_template_button')),
          );

          // Template v1 renders in the list with expected details and order.
          expect(find.text('Opening Kitchen'), findsOneWidget);
          expect(find.text('v1'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);
          expect(
            find.text('Schedule: Weekly (Mon, Wed, Fri) • 06:30–09:00'),
            findsOneWidget,
          );
          expect(
            find.text('Default Station: ${kitchenStation.name}'),
            findsOneWidget,
          );
          expect(
            find.textContaining(
              '1. Walk-in cooler temp • Measurement (0–4 °C) • Required photo',
            ),
            findsOneWidget,
          );
          expect(
            find.textContaining('2. Sanitize prep tables • Checkbox'),
            findsOneWidget,
          );
          expect(
            find.textContaining('3. Hot holding soup • Measurement (>= 60 °C)'),
            findsOneWidget,
          );

          // Verify persisted template via transport and capture its ID.
          final savedTemplates = await transport.listChecklistTemplates(
            token: adminLogin.accessToken,
            includeInactive: true,
          );
          expect(savedTemplates, hasLength(1));
          final templateId = savedTemplates.first.id;
          expect(savedTemplates.first.version, 1);

          // Edit the template -> version bumps to v2.
          await _tapVisible(
            tester,
            find.byKey(Key('edit_template_$templateId')),
          );
          expect(find.text('Edit Checklist Template (v1)'), findsOneWidget);

          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_title_field')),
            'Opening Kitchen v2',
          );
          // Remove the 3rd item (index 2).
          await _tapVisible(tester, find.byKey(const Key('remove_item_2')));
          await _tapVisible(
            tester,
            find.byKey(const Key('save_template_button')),
          );

          expect(find.text('Opening Kitchen v2'), findsOneWidget);
          expect(find.text('v2'), findsOneWidget);
          expect(find.text('Items (2)'), findsOneWidget);

          // Deactivate (archive) the template.
          await _tapVisible(
            tester,
            find.byKey(Key('deactivate_template_$templateId')),
          );
          expect(find.text('Archived'), findsOneWidget);
          expect(find.text('v2'), findsOneWidget);
          expect(
            find.byKey(Key('reactivate_template_$templateId')),
            findsOneWidget,
          );

          // Reactivate the template.
          await _tapVisible(
            tester,
            find.byKey(Key('reactivate_template_$templateId')),
          );
          expect(find.text('Active'), findsOneWidget);
          expect(find.text('v2'), findsOneWidget);
        },
      );

      testWidgets(
        'Admin Template Builder surfaces inline validation errors for invalid '
        'schedule times and inverted measurement bounds',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_adminStaff, password: 'admin-password');

          final adminStorage = await _createLoggedInStorage(
            transport,
            email: 'admin@shellysbistro.local',
            password: 'admin-password',
          );
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: adminStorage,
          );

          await harness.pumpApp(tester);
          await tester.pumpAndSettle();

          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_templates')),
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('new_template_button')),
          );

          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_title_field')),
            'Invalid Schedule Test',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('template_schedule_daily')),
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_open_time_field')),
            '14:00',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_due_time_field')),
            '09:00',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_label_0')),
            'Check oven',
          );

          await _tapVisible(
            tester,
            find.byKey(const Key('save_template_button')),
          );
          expect(
            find.byKey(const Key('template_builder_error')),
            findsOneWidget,
          );
          expect(find.textContaining('openTime'), findsOneWidget);

          // Fix times, switch item 0 to measurement with min > max.
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_open_time_field')),
            '07:00',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('template_due_time_field')),
            '09:00',
          );
          await _tapVisible(
            tester,
            find.byKey(const Key('item_type_measurement_0')),
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_unit_0')),
            '°C',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_min_0')),
            '10',
          );
          await _enterVisibleText(
            tester,
            find.byKey(const Key('item_max_0')),
            '4',
          );

          await _tapVisible(
            tester,
            find.byKey(const Key('save_template_button')),
          );
          expect(
            find.byKey(const Key('template_builder_error')),
            findsOneWidget,
          );
          expect(find.textContaining('minimum bound'), findsOneWidget);
        },
      );

      testWidgets(
        'Manager sees all active and archived Checklist Templates in read-only '
        'mode with all mutation controls hidden',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_managerStaff, password: 'manager-password');

          final adminLogin = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );

          final activeTemplate = await transport.createChecklistTemplate(
            accessToken: adminLogin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Daily Opening',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '06:00',
              dueTime: '08:30',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Cooler temp',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 0,
                  maxValue: 4,
                  photoRequirement: ChecklistPhotoRequirement.required,
                ),
              ],
            ),
          );

          final archivedTemplate = await transport.createChecklistTemplate(
            accessToken: adminLogin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Legacy Patio Check',
              assignedRoles: <StaffRole>[StaffRole.packager],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Lock patio door',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );
          await transport.deactivateChecklistTemplate(
            accessToken: adminLogin.accessToken,
            templateId: archivedTemplate.id,
          );

          final managerStorage = await _createLoggedInStorage(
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

          await _tapVisible(
            tester,
            find.byKey(const Key('manager_admin_tab_templates')),
          );

          expect(find.text('Checklist Templates'), findsOneWidget);
          expect(find.text('Read-only'), findsOneWidget);
          expect(find.text('Daily Opening'), findsOneWidget);
          expect(find.text('Legacy Patio Check'), findsOneWidget);
          expect(find.text('Active'), findsOneWidget);
          expect(find.text('Archived'), findsOneWidget);

          // All Admin-only builder and mutation controls are hidden.
          expect(find.byKey(const Key('new_template_button')), findsNothing);
          expect(
            find.byKey(Key('edit_template_${activeTemplate.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('deactivate_template_${activeTemplate.id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('reactivate_template_${archivedTemplate.id}')),
            findsNothing,
          );

          // Refresh works cleanly without error.
          await _tapVisible(
            tester,
            find.byKey(const Key('refresh_templates_button')),
          );
          expect(
            find.byKey(const Key('checklist_templates_error')),
            findsNothing,
          );
          expect(find.text('Daily Opening'), findsOneWidget);
        },
      );
    },
  );
}
