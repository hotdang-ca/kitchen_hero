import 'dart:typed_data';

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

final Uint8List _validPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@restaurant.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _samCook = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Sam Cook',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

const StaffMemberProfile _mayaPrep = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Maya Prep',
  roles: <StaffRole>[StaffRole.cook],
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
      email: 'admin@restaurant.local',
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

Future<void> _enterPin(WidgetTester tester, String digits) async {
  for (var i = 0; i < digits.length; i++) {
    final key = Key('pin_key_${digits[i]}');
    await tester.ensureVisible(find.byKey(key));
    await tester.tap(find.byKey(key));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Multi-photo item attachments & Station neutral/acting Checklists '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'neutral mode shows live read-only Checklists with WebSocket OVERDUE '
        'updates alongside avatars, prompts avatar+PIN on interaction, and '
        'two Staff Members switch via PIN to attach 2 photos, complete a run, '
        'inspect photo audit entries, and auto-clear after 60s idle',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829')
            ..registerStaffMember(_mayaPrep, pin: '1357');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@restaurant.local',
              password: 'admin-password',
            ),
          );

          final tabletStorage = await _createPairedStationStorage(
            transport,
            name: 'Main Kitchen',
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
                  label: 'Clean grill hood',
                  itemType: ChecklistItemType.checkbox,
                  photoRequirement: ChecklistPhotoRequirement.required,
                ),
                ChecklistTemplateItemInput(
                  label: 'Sanitize prep tables',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final run = transport.seedChecklistRun(
            template: template,
            dueAtUtc: DateTime.utc(2026, 7, 6, 15),
          );
          final photoItem = run.items[0];
          final secondItem = run.items[1];

          var pickCount = 0;
          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: tabletStorage,
            mediaPicker: () async {
              pickCount += 1;
              return MediaUploadRequest(
                bytes: _validPngBytes,
                contentType: MediaContentType.png,
              );
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(1280, 960));
          await tester.pumpAndSettle();

          // 1. Neutral mode displays both Staff Member avatars AND live
          //    read-only Checklist Runs.
          expect(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('station_staff_avatar_${_mayaPrep.id}')),
            findsOneWidget,
          );
          expect(find.text('Opening Kitchen Checks'), findsOneWidget);
          expect(find.text('0 / 2 required'), findsOneWidget);

          // Live WebSocket transition to Overdue updates neutral board!
          transport.markChecklistRunOverdue(run.run.id);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(Key('checklist_run_status_${run.run.id}')),
              matching: find.text('Overdue'),
            ),
            findsOneWidget,
          );

          // 2. Tapping a run card in neutral mode opens read-only detail, and
          //    tapping an item action prompts avatar + 4-digit PIN.
          final neutralRunCard =
              find.byKey(Key('checklist_run_card_${run.run.id}'));
          await tester.ensureVisible(neutralRunCard);
          await tester.tap(neutralRunCard);
          await tester.pumpAndSettle();

          final neutralAddPhotoBtn = find.byKey(
            Key('item_add_photo_button_${photoItem.id}'),
          );
          await tester.ensureVisible(neutralAddPhotoBtn);
          await tester.tap(neutralAddPhotoBtn);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();

          final closeDetailBtn = find.byKey(
            const Key('close_run_detail_button'),
          );
          await tester.ensureVisible(closeDetailBtn);
          await tester.tap(closeDetailBtn);
          await tester.pumpAndSettle();

          // Tapping "Start Ad-Hoc Run" in neutral mode also prompts for
          // avatar + 4-digit PIN.
          final startAdHocBtn = find.byKey(const Key('start_adhoc_run_button'));
          await tester.ensureVisible(startAdHocBtn);
          await tester.tap(startAdHocBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('station_pin_prompt_dialog')),
            findsOneWidget,
          );

          // Select Sam Cook from the prompt dialog and enter PIN 4829.
          await tester.tap(
            find.byKey(Key('station_prompt_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');

          // 3. Now in acting mode as Sam Cook with interactive Checklists.
          expect(find.text('Acting as: Sam Cook'), findsOneWidget);
          expect(find.text('Opening Kitchen Checks'), findsOneWidget);

          // Open the Checklist Run detail view.
          final runCard = find.byKey(Key('checklist_run_card_${run.run.id}'));
          await tester.ensureVisible(runCard);
          await tester.tap(runCard);
          await tester.pumpAndSettle();

          // 4. Attempting to check required-photo item with 0 photos surfaces
          //    clear inline error feedback on the item card.
          final checkPhotoItemBtn = find.byKey(
            Key('item_check_button_${photoItem.id}'),
          );
          await tester.ensureVisible(checkPhotoItemBtn);
          await tester.tap(checkPhotoItemBtn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('item_inline_error_${photoItem.id}')),
            findsOneWidget,
          );
          expect(
            find.textContaining('At least one photo is required'),
            findsWidgets,
          );

          // 5. Attach 2 photos via the multi-photo gallery.
          final addPhotoBtn = find.byKey(
            Key('item_add_photo_button_${photoItem.id}'),
          );
          expect(tester.getSize(addPhotoBtn).height, greaterThanOrEqualTo(56));
          await tester.ensureVisible(addPhotoBtn);
          await tester.tap(addPhotoBtn);
          await tester.pumpAndSettle();

          await tester.ensureVisible(addPhotoBtn);
          await tester.tap(addPhotoBtn);
          await tester.pumpAndSettle();

          expect(pickCount, 2);
          final updatedRunAfter2 = await transport.fetchChecklistRun(
            token: adminSession.accessToken,
            runId: run.run.id,
          );
          final attachedPhotos = updatedRunAfter2.items.first.photos;
          expect(attachedPhotos, hasLength(2));
          expect(
            find.byKey(Key('item_photo_thumbnail_${attachedPhotos[0].id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('item_photo_thumbnail_${attachedPhotos[1].id}')),
            findsOneWidget,
          );

          // 6. Now checking the required-photo item succeeds!
          await tester.ensureVisible(checkPhotoItemBtn);
          await tester.tap(checkPhotoItemBtn);
          await tester.pumpAndSettle();
          expect(
            find.byKey(Key('item_uncheck_button_${photoItem.id}')),
            findsOneWidget,
          );

          // 7. Sam Cook taps "Done / Switch" -> Maya Prep signs in via PIN.
          await tester.tap(
            find.byKey(const Key('station_done_switch_button')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Sam Cook'), findsNothing);

          final mayaAvatar = find.byKey(
            Key('station_staff_avatar_${_mayaPrep.id}'),
          );
          await tester.ensureVisible(mayaAvatar);
          await tester.tap(mayaAvatar);
          await tester.pumpAndSettle();
          await _enterPin(tester, '1357');
          expect(find.text('Acting as: Maya Prep'), findsOneWidget);

          // Maya opens the run, removes 1 of 2 photos (succeeds), then tries to
          // remove the final photo while checked (blocked with inline error).
          await tester.ensureVisible(runCard);
          await tester.tap(runCard);
          await tester.pumpAndSettle();

          final removePhoto1Btn = find.byKey(
            Key('item_photo_remove_button_${attachedPhotos[0].id}'),
          );
          await tester.ensureVisible(removePhoto1Btn);
          final removeBtnSize = tester.getSize(removePhoto1Btn);
          expect(removeBtnSize.width, greaterThanOrEqualTo(56));
          expect(removeBtnSize.height, greaterThanOrEqualTo(56));
          await tester.tap(removePhoto1Btn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('item_photo_thumbnail_${attachedPhotos[0].id}')),
            findsNothing,
          );
          expect(
            find.byKey(Key('item_photo_thumbnail_${attachedPhotos[1].id}')),
            findsOneWidget,
          );

          final removePhoto2Btn = find.byKey(
            Key('item_photo_remove_button_${attachedPhotos[1].id}'),
          );
          await tester.ensureVisible(removePhoto2Btn);
          await tester.tap(removePhoto2Btn);
          await tester.pumpAndSettle();

          expect(
            find.byKey(Key('item_photo_error_${photoItem.id}')),
            findsOneWidget,
          );
          expect(
            find.byKey(Key('item_photo_thumbnail_${attachedPhotos[1].id}')),
            findsOneWidget,
          );

          // 8. Maya checks the second required item -> run completes!
          final checkSecondBtn = find.byKey(
            Key('item_check_button_${secondItem.id}'),
          );
          await tester.ensureVisible(checkSecondBtn);
          await tester.tap(checkSecondBtn);
          await tester.pumpAndSettle();

          expect(
            find.descendant(
              of: find.byKey(const Key('run_detail_status_chip')),
              matching: find.text('Completed Late'),
            ),
            findsOneWidget,
          );

          // 9. Expand Item Audit Log and verify photo_added & photo_removed
          //    entries attributed to Sam Cook and Maya Prep at Main Kitchen.
          final auditToggle = find.byKey(const Key('item_audit_log_toggle'));
          await tester.ensureVisible(auditToggle);
          await tester.tap(auditToggle);
          await tester.pumpAndSettle();

          expect(find.textContaining('Photo added'), findsWidgets);
          expect(find.textContaining('Photo removed'), findsOneWidget);
          expect(find.textContaining('Sam Cook • Main Kitchen'), findsWidgets);
          expect(find.textContaining('Maya Prep • Main Kitchen'), findsWidgets);

          // 10. 60 seconds of inactivity auto-clears acting attribution back to
          //     neutral mode with avatars and live Checklists preview.
          await tester.pump(const Duration(seconds: 60));
          await tester.pumpAndSettle();
          expect(find.text('Acting as: Maya Prep'), findsNothing);
          expect(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
            findsOneWidget,
          );
          expect(find.text('Opening Kitchen Checks'), findsOneWidget);
        },
      );
    },
  );
}
