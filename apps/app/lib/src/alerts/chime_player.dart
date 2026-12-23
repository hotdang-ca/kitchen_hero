import 'package:material_ui/material_ui.dart';

/// Injectable platform seam for audible alert chime playback on high-priority
/// operational events (such as Kitchen/Packaging Station alerts).
abstract interface class ChimePlayer {
  /// Plays the alert chime once.
  ///
  /// Production implementations must handle platform audio errors (including
  /// Web browser autoplay restrictions prior to the first user gesture)
  /// gracefully.
  Future<void> play();

  /// Releases any underlying platform audio resources.
  void dispose();
}

/// Safe default [ChimePlayer] performing no audio I/O until real sound
/// playback is wired in.
class NoopChimePlayer implements ChimePlayer {
  const NoopChimePlayer();

  @override
  Future<void> play() async {}

  @override
  void dispose() {}
}

/// In-memory [ChimePlayer] fake for Seam 2 Flutter widget and flow tests.
class RecordingChimePlayer implements ChimePlayer {
  int playCount = 0;
  bool disposed = false;
  Exception? nextError;

  @override
  Future<void> play() async {
    final error = nextError;
    if (error != null) {
      throw error;
    }
    playCount += 1;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

/// Shell-level scope exposing the active [ChimePlayer] to descendant views.
class ChimePlayerScope extends InheritedWidget {
  const ChimePlayerScope({
    required this.chimePlayer,
    required super.child,
    super.key,
  });

  final ChimePlayer chimePlayer;

  static ChimePlayer of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ChimePlayerScope>();
    assert(scope != null, 'No ChimePlayerScope found in widget tree.');
    return scope!.chimePlayer;
  }

  static ChimePlayer? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ChimePlayerScope>()
        ?.chimePlayer;
  }

  @override
  bool updateShouldNotify(covariant ChimePlayerScope oldWidget) {
    return oldWidget.chimePlayer != chimePlayer;
  }
}
