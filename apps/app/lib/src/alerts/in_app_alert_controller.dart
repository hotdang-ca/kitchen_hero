import 'dart:async';

import 'package:kitchen_hero_app/src/alerts/chime_player.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Visual severity level for an ephemeral in-app alert banner.
enum InAppAlertSeverity {
  info,
  warning,
  urgent,
}

/// Role-based audience filter determining which high-priority WebSocket events
/// surface as in-app alert banners in the active workspace.
enum AlertWorkspaceAudience {
  kitchenPackaging,
  managerAdmin,
  driver;

  static AlertWorkspaceAudience fromSection(OperationalSection section) {
    return switch (section) {
      OperationalSection.kitchen ||
      OperationalSection.packaging =>
        AlertWorkspaceAudience.kitchenPackaging,
      OperationalSection.managerAdmin => AlertWorkspaceAudience.managerAdmin,
      OperationalSection.driver => AlertWorkspaceAudience.driver,
    };
  }
}

/// Immutable ephemeral alert rendered by the shell alert banner stack.
@immutable
class InAppAlert {
  const InAppAlert({
    required this.id,
    required this.eventType,
    required this.severity,
    required this.title,
    required this.message,
    required this.timestampUtc,
  });

  final String id;
  final String eventType;
  final InAppAlertSeverity severity;
  final String title;
  final String message;
  final DateTime timestampUtc;
}

/// Shell-level controller subscribing to [RealtimeConnectionController.events],
/// filtering high-priority operational escalations for the active workspace
/// Role, maintaining a capped ephemeral dismissible banner stack, and playing
/// a 2-second debounced device-local audible chime.
class InAppAlertController extends ChangeNotifier {
  InAppAlertController({
    required RealtimeConnectionController realtimeController,
    required ChimePlayer chimePlayer,
    required ChimePreferenceStore preferenceStore,
    this.maxVisibleBanners = 3,
    this.chimeDebounceDuration = const Duration(seconds: 2),
    this.bannerAutoDismissDuration = const Duration(seconds: 20),
    this.dedupeWindow = const Duration(seconds: 5),
  })  : _chimePlayer = chimePlayer,
        _preferenceStore = preferenceStore {
    _eventSubscription = realtimeController.events.listen(_handleRealtimeEvent);
  }

  final ChimePlayer _chimePlayer;
  final ChimePreferenceStore _preferenceStore;
  final int maxVisibleBanners;
  final Duration chimeDebounceDuration;
  final Duration bannerAutoDismissDuration;
  final Duration dedupeWindow;

  late final StreamSubscription<RealtimeEventEnvelope> _eventSubscription;

  final List<InAppAlert> _activeAlerts = <InAppAlert>[];
  final Map<String, Timer> _autoDismissTimers = <String, Timer>{};
  final Map<String, Timer> _recentEventTimers = <String, Timer>{};

  ChimeSessionMode? _sessionMode;
  AlertWorkspaceAudience? _activeAudience;
  String? _currentStaffMemberId;
  bool _chimeEnabled = false;
  int _preferenceGeneration = 0;

  bool _chimeOnCooldown = false;
  Timer? _chimeCooldownTimer;
  bool _disposed = false;

  List<InAppAlert> get activeAlerts =>
      List<InAppAlert>.unmodifiable(_activeAlerts);

  bool get chimeEnabled => _chimeEnabled;

  ChimeSessionMode? get sessionMode => _sessionMode;

  AlertWorkspaceAudience? get activeAudience => _activeAudience;

  /// Configures the active session mode and workspace audience when signing in,
  /// pairing a **Station**, or signing out.
  Future<void> configureSession({
    required ChimeSessionMode? sessionMode,
    required AlertWorkspaceAudience? audience,
    String? currentStaffMemberId,
  }) async {
    if (_disposed) return;

    final modeChanged = _sessionMode != sessionMode;
    final audienceChanged = _activeAudience != audience;
    _sessionMode = sessionMode;
    _activeAudience = audience;
    _currentStaffMemberId = currentStaffMemberId;

    if (sessionMode == null || audience == null) {
      _preferenceGeneration += 1;
      _chimeEnabled = false;
      _clearAllAlertsInternal();
      _resetCooldown();
      notifyListeners();
      return;
    }

    if (audienceChanged) {
      _clearAllAlertsInternal();
    }

    if (modeChanged) {
      _preferenceGeneration += 1;
      final generation = _preferenceGeneration;
      _chimeEnabled = sessionMode.defaultEnabled;
      notifyListeners();

      final stored = await _preferenceStore.readChimeEnabled(sessionMode);
      if (_disposed || generation != _preferenceGeneration) return;
      if (stored != null && stored != _chimeEnabled) {
        _chimeEnabled = stored;
        notifyListeners();
      }
      return;
    }

    if (audienceChanged) {
      notifyListeners();
    }
  }

  /// Updates the active workspace Role filter when a multi-Role **Staff
  /// Member** switches sections in `AdaptiveShell`.
  void setActiveAudience(
    AlertWorkspaceAudience audience, {
    String? currentStaffMemberId,
  }) {
    if (_disposed) return;
    final audienceChanged = _activeAudience != audience;
    _activeAudience = audience;
    if (currentStaffMemberId != null) {
      _currentStaffMemberId = currentStaffMemberId;
    }
    if (audienceChanged) {
      _clearAllAlertsInternal();
      notifyListeners();
    }
  }

  /// Toggles the device-local audible chime setting and persists it for the
  /// active session mode.
  Future<void> toggleChime() => setChimeEnabled(!_chimeEnabled);

  /// Sets and persists the device-local audible chime preference.
  Future<void> setChimeEnabled(bool enabled) async {
    if (_disposed) return;
    _preferenceGeneration += 1;
    if (_chimeEnabled != enabled) {
      _chimeEnabled = enabled;
      notifyListeners();
    }
    final mode = _sessionMode;
    if (mode != null) {
      await _preferenceStore.writeChimeEnabled(mode, enabled: enabled);
    }
  }

  /// Manually dismisses a single alert banner by [alertId].
  void dismissAlert(String alertId) {
    if (_disposed) return;
    final removed = _removeAlertById(alertId);
    if (removed) {
      notifyListeners();
    }
  }

  /// Dismisses all currently visible alert banners.
  void dismissAll() {
    if (_disposed || _activeAlerts.isEmpty) return;
    _clearAllAlertsInternal();
    notifyListeners();
  }

  void _handleRealtimeEvent(RealtimeEventEnvelope event) {
    if (_disposed) return;
    final audience = _activeAudience;
    if (audience == null) return;

    final alert = _mapEventToAlert(
      event: event,
      audience: audience,
      currentStaffMemberId: _currentStaffMemberId,
    );
    if (alert == null) return;

    final dedupeKey = _dedupeKeyFor(event);
    if (_recentEventTimers.containsKey(dedupeKey)) {
      return;
    }
    _recentEventTimers[dedupeKey] = Timer(dedupeWindow, () {
      _recentEventTimers.remove(dedupeKey);
    });

    _enqueueAlert(alert);
    _triggerChimeIfEligible();
  }

  void _enqueueAlert(InAppAlert alert) {
    _activeAlerts.insert(0, alert);
    _autoDismissTimers[alert.id] = Timer(bannerAutoDismissDuration, () {
      if (_disposed) return;
      if (_removeAlertById(alert.id)) {
        notifyListeners();
      }
    });

    while (_activeAlerts.length > maxVisibleBanners) {
      final dropped = _activeAlerts.removeLast();
      _autoDismissTimers.remove(dropped.id)?.cancel();
    }

    notifyListeners();
  }

  void _triggerChimeIfEligible() {
    if (!_chimeEnabled || _chimeOnCooldown) return;
    _chimeOnCooldown = true;
    _chimeCooldownTimer?.cancel();
    _chimeCooldownTimer = Timer(chimeDebounceDuration, () {
      _chimeOnCooldown = false;
    });
    unawaited(_playChimeSafely());
  }

  Future<void> _playChimeSafely() async {
    try {
      await _chimePlayer.play();
    } on Object {
      // Silently tolerate Web browser autoplay blocks and platform audio
      // failures so live service is never interrupted.
    }
  }

  bool _removeAlertById(String alertId) {
    final index = _activeAlerts.indexWhere((a) => a.id == alertId);
    if (index == -1) return false;
    _activeAlerts.removeAt(index);
    _autoDismissTimers.remove(alertId)?.cancel();
    return true;
  }

  void _clearAllAlertsInternal() {
    _activeAlerts.clear();
    for (final timer in _autoDismissTimers.values) {
      timer.cancel();
    }
    _autoDismissTimers.clear();
  }

  void _resetCooldown() {
    _chimeOnCooldown = false;
    _chimeCooldownTimer?.cancel();
    _chimeCooldownTimer = null;
  }

  String _dedupeKeyFor(RealtimeEventEnvelope event) {
    final p = event.payload;
    if (event.eventType == RealtimeEventTypes.orderKitchenReadinessUpdated) {
      return '${event.eventType}:${p['orderId']}:${p['zone']}:${p['action']}:'
          '${p['updatedAtUtc'] ?? ''}';
    }
    return '${event.eventType}:${event.id}';
  }

  InAppAlert? _mapEventToAlert({
    required RealtimeEventEnvelope event,
    required AlertWorkspaceAudience audience,
    required String? currentStaffMemberId,
  }) {
    final p = event.payload;
    switch (event.eventType) {
      case RealtimeEventTypes.alertOrderMidFlightEdited:
        if (audience != AlertWorkspaceAudience.kitchenPackaging &&
            audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final orderNumber = _readString(p, 'orderNumber') ?? 'Catering Order';
        final clientName = _readString(p, 'clientName');
        final suffix = clientName == null ? '' : ' ($clientName)';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.urgent,
          title: 'Mid-Flight Catering Order Edit',
          message: '$orderNumber$suffix was edited in flight. Review Pack List '
              'changes.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.alertKitchenDelayEta:
        if (audience != AlertWorkspaceAudience.kitchenPackaging &&
            audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final orderNumber = _readString(p, 'orderNumber') ?? 'Catering Order';
        final zone = _formatZone(_readString(p, 'zone'));
        final reason = _readString(p, 'delayReason');
        final detail = reason == null || reason.isEmpty ? '' : ' — $reason';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.warning,
          title: 'Kitchen Delay ETA',
          message: '$orderNumber ($zone)$detail',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.orderKitchenReadinessUpdated:
        if (audience != AlertWorkspaceAudience.kitchenPackaging) {
          return null;
        }
        final action = _readString(p, 'action');
        if (action != KitchenReadinessAction.markReady.wireValue) {
          return null;
        }
        final orderNumber = _readString(p, 'orderNumber') ?? 'Catering Order';
        final zone = _formatZone(_readString(p, 'zone'));
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.info,
          title: '$zone Food Ready',
          message: '$orderNumber $zone items are ready for packaging.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.checklistRunOverdue:
        if (audience != AlertWorkspaceAudience.kitchenPackaging &&
            audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final title = _readString(p, 'title') ?? 'Checklist Run';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.warning,
          title: 'Overdue Checklist Run',
          message: '$title is past its due window.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.alertMeasurementOutOfRange:
        if (audience != AlertWorkspaceAudience.kitchenPackaging &&
            audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final itemLabel = _readString(p, 'itemLabel') ?? 'Measurement';
        final runTitle = _readString(p, 'runTitle');
        final value = p['measurementValue'];
        final unit = _readString(p, 'measurementUnit') ?? '';
        final reading = value == null ? '' : ' ($value$unit)';
        final runSuffix = runTitle == null ? '' : ' in $runTitle';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.urgent,
          title: 'Out-of-Range Measurement',
          message: '$itemLabel$reading$runSuffix is outside safe bounds.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.alertVarianceCreated:
        if (audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final orderNumber = _readString(p, 'orderNumber') ?? 'Catering Order';
        final component = _readString(p, 'componentName') ??
            (_readString(p, 'handoffId') != null ? 'Handoff' : 'Pack Item');
        final varianceType = _readString(p, 'varianceType') ?? 'variance';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.warning,
          title: 'New Variance Logged',
          message: '$orderNumber: $component marked $varianceType.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.alertConditionReportCreated:
        if (audience != AlertWorkspaceAudience.managerAdmin) {
          return null;
        }
        final assetName = _readString(p, 'assetName') ?? 'Vehicle';
        final severity = _readString(p, 'severity');
        final isUnsafe =
            severity == ConditionReportSeverity.unsafeDoNotUse.wireValue;
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity:
              isUnsafe ? InAppAlertSeverity.urgent : InAppAlertSeverity.warning,
          title: 'New Condition Report',
          message: isUnsafe
              ? '$assetName flagged Unsafe — Do Not Use.'
              : 'Condition Report logged for $assetName.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.alertVehicleOutOfService:
        if (audience != AlertWorkspaceAudience.managerAdmin &&
            audience != AlertWorkspaceAudience.driver) {
          return null;
        }
        final vehicleName = _readString(p, 'vehicleName') ?? 'Vehicle';
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.urgent,
          title: 'Vehicle Out of Service',
          message: '$vehicleName has been locked out of service.',
          timestampUtc: event.timestampUtc,
        );

      case RealtimeEventTypes.tripCreated:
        if (audience != AlertWorkspaceAudience.driver) {
          return null;
        }
        final driverStaffId = _readString(p, 'driverStaffId');
        if (driverStaffId != null &&
            currentStaffMemberId != null &&
            driverStaffId != currentStaffMemberId) {
          return null;
        }
        final purpose = _formatTripPurpose(_readString(p, 'purpose'));
        return InAppAlert(
          id: event.id,
          eventType: event.eventType,
          severity: InAppAlertSeverity.info,
          title: 'New Trip Assigned',
          message: '$purpose Trip is ready for dispatch.',
          timestampUtc: event.timestampUtc,
        );

      default:
        return null;
    }
  }

  String? _readString(Map<String, Object?> map, String key) {
    final value = map[key];
    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }
    return null;
  }

  String _formatZone(String? rawZone) {
    if (rawZone == null) return 'Kitchen';
    return PackZone.tryFromWireValue(rawZone)?.displayName ?? 'Kitchen';
  }

  String _formatTripPurpose(String? rawPurpose) {
    if (rawPurpose == null) return 'Delivery';
    final parsed = TripPurpose.tryFromWireValue(rawPurpose);
    return parsed?.displayName ?? rawPurpose;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_eventSubscription.cancel());
    _clearAllAlertsInternal();
    _resetCooldown();
    for (final timer in _recentEventTimers.values) {
      timer.cancel();
    }
    _recentEventTimers.clear();
    super.dispose();
  }
}

/// Shell-level scope exposing [InAppAlertController] to navigation shells and
/// feature views.
class InAppAlertScope extends InheritedNotifier<InAppAlertController> {
  const InAppAlertScope({
    required InAppAlertController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static InAppAlertController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<InAppAlertScope>()
        ?.notifier;
  }

  static InAppAlertController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No InAppAlertScope found in widget tree.');
    return controller!;
  }
}
