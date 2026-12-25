import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: 'The Restaurant',
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 23, 18),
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

void main() {
  group('Sprint 4 platform and transport seams', () {
    test('InMemoryOfflineQueueStore preserves FIFO order and JSON isolation',
        () async {
      final store = InMemoryOfflineQueueStore();
      expect(await store.readEntries(), isEmpty);

      final first = <String, Object?>{
        'idempotencyKey': 'key-1',
        'operationType': 'checklist_item_update',
        'payload': <String, Object?>{'state': 'checked'},
      };
      final second = <String, Object?>{
        'idempotencyKey': 'key-2',
        'operationType': 'pack_item_resolve',
        'payload': <String, Object?>{'status': 'packed'},
      };

      await store.writeEntries(<Map<String, Object?>>[first, second]);

      // Mutating caller maps after write must not mutate stored entries.
      first['operationType'] = 'mutated';

      final loaded = await store.readEntries();
      expect(loaded, hasLength(2));
      expect(loaded[0]['idempotencyKey'], 'key-1');
      expect(loaded[0]['operationType'], 'checklist_item_update');
      expect(loaded[1]['idempotencyKey'], 'key-2');

      await store.clear();
      expect(await store.readEntries(), isEmpty);
    });

    test('RecordingChimePlayer tracks plays, errors, and disposal', () async {
      final player = RecordingChimePlayer();
      expect(player.playCount, 0);
      expect(player.disposed, isFalse);

      await player.play();
      await player.play();
      expect(player.playCount, 2);

      player.nextError = Exception('Autoplay blocked');
      await expectLater(player.play, throwsException);
      expect(player.playCount, 2);

      player.dispose();
      expect(player.disposed, isTrue);
    });

    testWidgets(
      'AppTestHarness injects ChimePlayer and OfflineQueueStore into scopes '
      'and KitchenHeroApp provides safe defaults when omitted',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.healthy(
          readiness: _healthyReadiness(),
        )..registerStaffMember(_adminStaff, password: 'admin-password');
        final chimePlayer = RecordingChimePlayer();
        final queueStore = InMemoryOfflineQueueStore(
          initialEntries: <Map<String, Object?>>[
            <String, Object?>{'idempotencyKey': 'seeded-1'},
          ],
        );

        final harness = AppTestHarness(
          transport: transport,
          chimePlayer: chimePlayer,
          offlineQueueStore: queueStore,
        );

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        final context = tester.element(find.byType(Scaffold).first);
        final resolvedChime = ChimePlayerScope.of(context);
        final resolvedStore = OfflineQueueStoreScope.of(context);

        expect(identical(resolvedChime, chimePlayer), isTrue);
        expect(identical(resolvedStore, queueStore), isTrue);

        await resolvedChime.play();
        expect(chimePlayer.playCount, 1);
        final entries = await resolvedStore.readEntries();
        expect(entries.single['idempotencyKey'], 'seeded-1');

        // Also verify KitchenHeroApp provides safe defaults when omitted.
        await tester.pumpWidget(
          KitchenHeroApp(
            key: UniqueKey(),
            transport: transport,
            sessionStorage: InMemorySessionStorage(),
          ),
        );
        await tester.pumpAndSettle();

        final defaultContext = tester.element(find.byType(Scaffold).first);
        final defaultChime = ChimePlayerScope.of(defaultContext);
        final defaultStore = OfflineQueueStoreScope.of(defaultContext);
        expect(defaultChime, isA<AssetChimePlayer>());
        expect(
          (defaultChime as AssetChimePlayer).assetPath,
          'audio/alert_chime.wav',
        );
        expect(defaultStore, isA<SharedPreferencesOfflineQueueStore>());
      },
    );

    test(
        'InMemoryKitchenHeroTransport invokes uploadMedia onProgress and '
        'records idempotencyKey on operational mutations', () async {
      final transport = InMemoryKitchenHeroTransport.healthy(
        readiness: _healthyReadiness(),
      )..registerStaffMember(_adminStaff, password: 'admin-password');

      final session = await transport.loginIndividual(
        const IndividualLoginRequest(
          email: 'admin@restaurant.local',
          password: 'admin-password',
        ),
      );

      final progress = <double>[];
      await transport.uploadMedia(
        token: session.accessToken,
        request: MediaUploadRequest(
          bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
          contentType: MediaContentType.png,
        ),
        onProgress: progress.add,
      );

      expect(progress, equals(<double>[0, 1]));

      final template = await transport.createChecklistTemplate(
        accessToken: session.accessToken,
        request: const CreateChecklistTemplateRequest(
          title: 'Opening',
          assignedRoles: <StaffRole>[StaffRole.admin],
          scheduleType: ChecklistScheduleType.adHoc,
          items: <ChecklistTemplateItemInput>[
            ChecklistTemplateItemInput(
              label: 'Check fridge',
              itemType: ChecklistItemType.checkbox,
            ),
          ],
        ),
      );
      final run = await transport.startAdHocChecklistRun(
        token: session.accessToken,
        request: StartAdHocChecklistRunRequest(templateId: template.id),
      );
      await transport.updateChecklistRunItem(
        token: session.accessToken,
        runId: run.run.id,
        itemId: run.items.first.id,
        request: const UpdateChecklistRunItemRequest(
          state: ChecklistRunItemState.checked,
        ),
        idempotencyKey: 'idem-in-mem-1',
      );

      expect(transport.recordedIdempotencyKeys, contains('idem-in-mem-1'));
    });
  });
}
