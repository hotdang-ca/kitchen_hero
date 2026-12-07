import 'dart:async';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Manages ephemeral acting Staff Member attribution on a paired shared
/// Station tablet, automatically clearing attribution back to neutral Station
/// mode after the Station's configured idle timeout.
class StationActingController extends ChangeNotifier {
  StationActingController({
    required Duration idleTimeout,
  }) : _idleTimeout = idleTimeout;

  Duration _idleTimeout;
  StationActingSession? _actingSession;
  Timer? _idleTimer;

  StationActingSession? get actingSession => _actingSession;

  bool get isActing => _actingSession != null;

  void startActingSession(StationActingSession session) {
    _actingSession = session;
    _restartIdleTimer();
    notifyListeners();
  }

  void recordInteraction() {
    if (_actingSession == null) return;
    _restartIdleTimer();
  }

  void clearActingSession() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_actingSession == null) return;
    _actingSession = null;
    notifyListeners();
  }

  void updateIdleTimeout(Duration idleTimeout) {
    if (_idleTimeout == idleTimeout) return;
    _idleTimeout = idleTimeout;
    if (_actingSession != null) {
      _restartIdleTimer();
    }
  }

  void _restartIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = Timer(_idleTimeout, clearActingSession);
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _idleTimer = null;
    super.dispose();
  }
}

/// Exposes the active [StationActingController] to all descendant Station
/// workspace views (such as Checklists, Pack Lists, and Media uploads).
class StationActingScope extends InheritedNotifier<StationActingController> {
  const StationActingScope({
    required StationActingController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static StationActingController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<StationActingScope>()
        ?.notifier;
  }

  static StationActingController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(
      controller != null,
      'No StationActingScope found in widget tree.',
    );
    return controller!;
  }
}
