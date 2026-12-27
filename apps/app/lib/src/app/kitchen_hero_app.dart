import 'dart:async';

import 'package:kitchen_hero_app/src/alerts/chime_player.dart';
import 'package:kitchen_hero_app/src/alerts/in_app_alert_controller.dart';
import 'package:kitchen_hero_app/src/auth/auth_controller.dart';
import 'package:kitchen_hero_app/src/auth/login_screen.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/history/csv_file_saver.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_app/src/offline/offline_queue_store.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/shell/adaptive_shell.dart';
import 'package:kitchen_hero_app/src/stations/station_pairing_screen.dart';
import 'package:kitchen_hero_app/src/stations/station_shell.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class KitchenHeroApp extends StatefulWidget {
  const KitchenHeroApp({
    required this.transport,
    this.sessionStorage,
    this.mediaPicker,
    this.mediaPickerAdapter,
    this.imageCompressor,
    this.chimePlayer,
    this.chimePreferenceStore,
    this.csvFileSaver,
    this.offlineQueueStore,
    super.key,
  });

  final KitchenHeroTransport transport;
  final SessionStorage? sessionStorage;
  final MediaFilePicker? mediaPicker;
  final MediaPickerAdapter? mediaPickerAdapter;
  final MediaImageCompressor? imageCompressor;
  final ChimePlayer? chimePlayer;
  final ChimePreferenceStore? chimePreferenceStore;
  final CsvFileSaver? csvFileSaver;
  final OfflineQueueStore? offlineQueueStore;

  @override
  State<KitchenHeroApp> createState() => _KitchenHeroAppState();
}

class _KitchenHeroAppState extends State<KitchenHeroApp> {
  late final AuthController _authController;
  late final RealtimeConnectionController _realtimeController;
  late final ChimePlayer _chimePlayer;
  late final bool _ownsChimePlayer;
  late final ChimePreferenceStore _chimePreferenceStore;
  late final InAppAlertController _alertController;
  late final OfflineQueueStore _offlineQueueStore;
  late final OfflineWriteQueueController _offlineQueueController;
  String? _lastRealtimeToken;

  @override
  void initState() {
    super.initState();
    _ownsChimePlayer = widget.chimePlayer == null;
    _chimePlayer = widget.chimePlayer ?? AssetChimePlayer();
    _chimePreferenceStore =
        widget.chimePreferenceStore ?? SharedPreferencesChimePreferenceStore();
    _offlineQueueStore =
        widget.offlineQueueStore ?? SharedPreferencesOfflineQueueStore();
    _authController = AuthController(
      transport: widget.transport,
      sessionStorage: widget.sessionStorage ?? SecureSessionStorage(),
    );
    _realtimeController = RealtimeConnectionController(
      transport: widget.transport,
      onTerminalAuthError: _handleRealtimeTerminalAuthError,
    );
    _offlineQueueController = OfflineWriteQueueController(
      transport: widget.transport,
      store: _offlineQueueStore,
      realtimeController: _realtimeController,
    );
    _alertController = InAppAlertController(
      realtimeController: _realtimeController,
      chimePlayer: _chimePlayer,
      preferenceStore: _chimePreferenceStore,
    );
    _authController.addListener(_syncRealtimeConnection);
    _authController.restoreSession();
  }

  @override
  void dispose() {
    _authController.removeListener(_syncRealtimeConnection);
    _offlineQueueController.dispose();
    _alertController.dispose();
    _realtimeController.dispose();
    _authController.dispose();
    if (_ownsChimePlayer) {
      _chimePlayer.dispose();
    }
    super.dispose();
  }

  void _syncRealtimeConnection() {
    switch (_authController.status) {
      case AuthStatus.authenticated:
        final session = _authController.session;
        if (session == null) return;
        final token = session.accessToken;
        if (_lastRealtimeToken == token) return;
        _lastRealtimeToken = token;
        final sections = session.staffMember.accessibleSections;
        final defaultAudience = sections.isEmpty
            ? null
            : AlertWorkspaceAudience.fromSection(sections.first);
        final preserveAudience =
            _alertController.sessionMode == ChimeSessionMode.individual &&
                _alertController.activeAudience != null;
        unawaited(
          _alertController.configureSession(
            sessionMode: ChimeSessionMode.individual,
            audience: preserveAudience
                ? _alertController.activeAudience
                : defaultAudience,
            currentStaffMemberId: session.staffMember.id,
          ),
        );
        unawaited(
          _realtimeController.connect(
            token: token,
            topics: _topicsForStaffMember(session.staffMember),
          ),
        );
        unawaited(
          _offlineQueueController.configureSession(
            sessionScope: 'individual:${session.staffMember.id}',
            authToken: token,
            isStationSession: false,
          ),
        );
      case AuthStatus.stationPaired:
        final stationSession = _authController.stationSession;
        if (stationSession == null) return;
        final token = stationSession.deviceToken;
        if (_lastRealtimeToken == token) return;
        _lastRealtimeToken = token;
        unawaited(
          _alertController.configureSession(
            sessionMode: ChimeSessionMode.station,
            audience: AlertWorkspaceAudience.kitchenPackaging,
          ),
        );
        unawaited(
          _realtimeController.connect(
            token: token,
            topics: _topicsForStation(stationSession.station),
          ),
        );
        unawaited(
          _offlineQueueController.configureSession(
            sessionScope: 'station:${stationSession.station.id}',
            authToken: token,
            isStationSession: true,
          ),
        );
      case AuthStatus.initializing:
      case AuthStatus.unauthenticated:
        if (_alertController.sessionMode != null) {
          unawaited(
            _alertController.configureSession(
              sessionMode: null,
              audience: null,
            ),
          );
        }
        if (_offlineQueueController.sessionScope != null) {
          unawaited(
            _offlineQueueController.configureSession(
              sessionScope: null,
              authToken: null,
              isStationSession: false,
            ),
          );
        }
        if (_lastRealtimeToken == null &&
            _realtimeController.status ==
                RealtimeConnectionStatus.disconnected) {
          return;
        }
        _lastRealtimeToken = null;
        unawaited(_realtimeController.disconnect());
    }
  }

  Future<void> _handleRealtimeTerminalAuthError(String errorCode) async {
    _lastRealtimeToken = null;
    if (_authController.status == AuthStatus.stationPaired) {
      await _authController.verifyStationSession();
      return;
    }
    if (_authController.status == AuthStatus.authenticated) {
      await _authController.restoreSession();
    }
  }

  Set<EventTopic> _topicsForStaffMember(StaffMemberProfile staffMember) {
    final topics = <EventTopic>{EventTopic.alerts};
    for (final section in staffMember.accessibleSections) {
      switch (section) {
        case OperationalSection.kitchen:
          topics.addAll(const <EventTopic>[
            EventTopic.checklists,
            EventTopic.orders,
            EventTopic.packaging,
          ]);
        case OperationalSection.packaging:
          topics.addAll(const <EventTopic>[
            EventTopic.checklists,
            EventTopic.orders,
            EventTopic.packaging,
            EventTopic.trips,
          ]);
        case OperationalSection.driver:
          topics.addAll(const <EventTopic>[
            EventTopic.checklists,
            EventTopic.orders,
            EventTopic.packaging,
            EventTopic.trips,
          ]);
        case OperationalSection.managerAdmin:
          topics.addAll(EventTopic.values);
      }
    }
    return topics;
  }

  Set<EventTopic> _topicsForStation(StationSummary station) {
    return switch (station.defaultView) {
      StationDefaultView.kitchen => const <EventTopic>{
          EventTopic.checklists,
          EventTopic.orders,
          EventTopic.packaging,
          EventTopic.alerts,
        },
      StationDefaultView.packaging => const <EventTopic>{
          EventTopic.checklists,
          EventTopic.orders,
          EventTopic.packaging,
          EventTopic.trips,
          EventTopic.alerts,
        },
    };
  }

  @override
  Widget build(BuildContext context) {
    return ChimePlayerScope(
      chimePlayer: _chimePlayer,
      child: CsvFileSaverScope(
        csvFileSaver: widget.csvFileSaver ?? const PlatformCsvFileSaver(),
        child: InAppAlertScope(
          controller: _alertController,
          child: OfflineQueueStoreScope(
            store: _offlineQueueStore,
            child: OfflineWriteQueueScope(
              controller: _offlineQueueController,
              child: MediaPipelineScope(
                mediaPicker: widget.mediaPicker,
                mediaPickerAdapter:
                    widget.mediaPickerAdapter ?? PlatformMediaPicker(),
                imageCompressor:
                    widget.imageCompressor ?? defaultMediaImageCompressor,
                child: RealtimeConnectionScope(
                  controller: _realtimeController,
                  child: MaterialApp(
                    title: 'Kitchen Hero',
                    theme: ThemeData(
                      colorScheme: ColorScheme.fromSeed(
                        seedColor: const Color(0xFF2E6F40),
                      ),
                      useMaterial3: true,
                    ),
                    home: ListenableBuilder(
                      listenable: _authController,
                      builder: (context, _) {
                        return switch (_authController.status) {
                          AuthStatus.initializing => const Scaffold(
                              body: Center(child: CircularProgressIndicator()),
                            ),
                          AuthStatus.unauthenticated => switch (
                                _authController.entryMode) {
                              UnauthenticatedEntryMode.staffLogin =>
                                LoginScreen(
                                  transport: widget.transport,
                                  authController: _authController,
                                ),
                              UnauthenticatedEntryMode.stationPairing =>
                                StationPairingScreen(
                                  transport: widget.transport,
                                  authController: _authController,
                                ),
                            },
                          AuthStatus.authenticated => AdaptiveShell(
                              staffMember: _authController.staffMember!,
                              onSignOut: _authController.signOut,
                              transport: widget.transport,
                              accessToken: _authController.session!.accessToken,
                            ),
                          AuthStatus.stationPaired => StationShell(
                              stationSession: _authController.stationSession!,
                              transport: widget.transport,
                              onRefreshStatus:
                                  _authController.verifyStationSession,
                            ),
                        };
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
