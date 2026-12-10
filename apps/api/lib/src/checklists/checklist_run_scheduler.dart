import 'dart:async';
import 'dart:io';

import 'package:kitchen_hero_api/src/checklists/checklist_run_service.dart';

/// Periodic background scheduler that triggers idempotent Checklist Run
/// generation and `open` -> `overdue` sweeps on a fixed interval (default 60s),
/// with clean shutdown that cancels the timer and awaits any in-flight tick.
class ChecklistRunScheduler {
  ChecklistRunScheduler({
    required ChecklistRunService runService,
    this.interval = const Duration(seconds: 60),
    void Function(Object error, StackTrace stackTrace)? onError,
  })  : _runService = runService,
        _onError = onError;

  final ChecklistRunService _runService;
  final Duration interval;
  final void Function(Object error, StackTrace stackTrace)? _onError;

  Timer? _timer;
  Future<ChecklistCatchUpResult>? _inFlightTick;
  bool _stopped = false;

  bool get isRunning => _timer != null;

  /// Starts the periodic background timer (idempotent). Optionally triggers an
  /// immediate catch-up tick on startup.
  void start({bool runImmediately = true}) {
    if (_timer != null) return;
    _stopped = false;
    if (runImmediately) {
      unawaited(_safeTick());
    }
    _timer = Timer.periodic(interval, (_) {
      unawaited(_safeTick());
    });
  }

  /// Executes a single catch-up tick, coalescing overlapping calls while a tick
  /// is already in flight.
  Future<ChecklistCatchUpResult> runTick() {
    final active = _inFlightTick;
    if (active != null) {
      return active;
    }

    final future = _runService.runScheduledCatchUp();
    _inFlightTick = future;
    return future.whenComplete(() {
      if (identical(_inFlightTick, future)) {
        _inFlightTick = null;
      }
    });
  }

  /// Stops the periodic timer and awaits any currently running tick before
  /// returning so server/test shutdown never leaks timers or races with pool
  /// disposal.
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    _timer = null;

    final active = _inFlightTick;
    if (active != null) {
      try {
        await active;
      } on Object catch (_) {
        // Ignore errors during shutdown teardown.
      }
    }
  }

  Future<void> _safeTick() async {
    if (_stopped) return;
    try {
      await runTick();
    } on Object catch (error, stackTrace) {
      if (_stopped) return;
      final onError = _onError;
      if (onError != null) {
        onError(error, stackTrace);
      } else {
        stderr.writeln('ChecklistRunScheduler tick failed: $error');
      }
    }
  }
}
