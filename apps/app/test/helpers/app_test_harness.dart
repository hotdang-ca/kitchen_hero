import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/alerts/chime_player.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/history/csv_file_saver.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/offline/offline_queue_store.dart';
import 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kitchen_hero_app/src/alerts/chime_player.dart'
    show
        AssetChimePlayer,
        ChimePlayer,
        ChimePlayerScope,
        ChimePreferenceStore,
        ChimeSessionMode,
        InMemoryChimePreferenceStore,
        NoopChimePlayer,
        RecordingChimePlayer,
        SharedPreferencesChimePreferenceStore;
export 'package:kitchen_hero_app/src/alerts/in_app_alert_controller.dart'
    show
        AlertWorkspaceAudience,
        InAppAlert,
        InAppAlertController,
        InAppAlertScope,
        InAppAlertSeverity;
export 'package:kitchen_hero_app/src/auth/session_storage.dart'
    show InMemorySessionStorage;
export 'package:kitchen_hero_app/src/history/csv_file_saver.dart'
    show
        CsvFileSaver,
        CsvFileSaverScope,
        PlatformCsvFileSaver,
        RecordingCsvFileSaver;
export 'package:kitchen_hero_app/src/offline/offline_queue_store.dart'
    show
        InMemoryOfflineQueueStore,
        OfflineQueueStore,
        OfflineQueueStoreScope,
        SharedPreferencesOfflineQueueStore;
export 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart'
    show
        OfflineMutationResult,
        OfflineQueueSyncedEvent,
        OfflineWriteQueueController,
        OfflineWriteQueueScope;
export 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart'
    show ManagerAdminTab;

part 'transport/in_memory_auth_staff_stations_mixin.dart';
part 'transport/in_memory_catering_mixin.dart';
part 'transport/in_memory_checklists_mixin.dart';
part 'transport/in_memory_fleet_trips_mixin.dart';
part 'transport/in_memory_operations_mixin.dart';
part 'transport/in_memory_transport_base.dart';

/// In-memory [KitchenHeroTransport] fake for Seam 2 Flutter widget and
/// flow tests, composed from per-domain transport mixins.
class InMemoryKitchenHeroTransport extends _InMemoryTransportBase
    with
        _InMemoryAuthStaffStationsMixin,
        _InMemoryChecklistsMixin,
        _InMemoryCateringMixin,
        _InMemoryFleetTripsMixin,
        _InMemoryOperationsMixin {
  InMemoryKitchenHeroTransport.healthy({
    required super.readiness,
    super.liveness,
  }) : super.healthy();

  InMemoryKitchenHeroTransport.unavailable(super.exception)
      : super.unavailable();

  InMemoryKitchenHeroTransport.unreachable({
    super.message,
  }) : super.unreachable();
}

/// Seam 2 canonical Flutter widget/flow harness pumping the real app shell
/// wired to [InMemoryKitchenHeroTransport], [InMemorySessionStorage],
/// [RecordingChimePlayer], and [InMemoryOfflineQueueStore].
class AppTestHarness {
  AppTestHarness({
    required this.transport,
    SessionStorage? sessionStorage,
    this.mediaPicker,
    this.imageCompressor,
    ChimePlayer? chimePlayer,
    ChimePreferenceStore? chimePreferenceStore,
    CsvFileSaver? csvFileSaver,
    OfflineQueueStore? offlineQueueStore,
  })  : sessionStorage = sessionStorage ?? InMemorySessionStorage(),
        chimePlayer = chimePlayer ?? RecordingChimePlayer(),
        chimePreferenceStore =
            chimePreferenceStore ?? InMemoryChimePreferenceStore(),
        csvFileSaver = csvFileSaver ?? RecordingCsvFileSaver(),
        offlineQueueStore = offlineQueueStore ?? InMemoryOfflineQueueStore();

  final InMemoryKitchenHeroTransport transport;
  final SessionStorage sessionStorage;
  final MediaFilePicker? mediaPicker;
  final MediaImageCompressor? imageCompressor;
  final ChimePlayer chimePlayer;
  final ChimePreferenceStore chimePreferenceStore;
  final CsvFileSaver csvFileSaver;
  final OfflineQueueStore offlineQueueStore;

  Future<void> pumpApp(
    WidgetTester tester, {
    Size viewportSize = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      KitchenHeroApp(
        key: UniqueKey(),
        transport: transport,
        sessionStorage: sessionStorage,
        mediaPicker: mediaPicker,
        imageCompressor: imageCompressor,
        chimePlayer: chimePlayer,
        chimePreferenceStore: chimePreferenceStore,
        csvFileSaver: csvFileSaver,
        offlineQueueStore: offlineQueueStore,
      ),
    );
  }
}

/// Scrolls the scrollable `Manager/Admin` tab bar until [tab] is visible, taps
/// it, and settles the transition.
Future<void> tapManagerAdminTab(
  WidgetTester tester,
  ManagerAdminTab tab,
) async {
  final finder = find.byKey(tab.tabKey);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Verifies that every interactive button and choice chip inside [scope]
/// meets the shared counter tablet glove-ergonomics minimum height (`>= 56px`).
void expectGloveFriendlyTargets(
  WidgetTester tester,
  Finder scope, {
  double minHeight = 56,
}) {
  final targets = <Finder>[
    find.descendant(of: scope, matching: find.byType(FilledButton)),
    find.descendant(of: scope, matching: find.byType(OutlinedButton)),
    find.descendant(of: scope, matching: find.byType(TextButton)),
    find.descendant(of: scope, matching: find.byType(ChoiceChip)),
  ];
  for (final group in targets) {
    final elements = group.evaluate().toList(growable: false);
    for (var i = 0; i < elements.length; i++) {
      final size = tester.getSize(group.at(i));
      expect(
        size.height,
        greaterThanOrEqualTo(minHeight),
        reason: 'Interactive control ${elements[i].widget} must be at least '
            '${minHeight}px tall for glove-friendly tablet ergonomics.',
      );
    }
  }
}
