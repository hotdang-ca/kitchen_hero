import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Relative asset path inside `apps/app/assets/` for the bundled alert chime
/// (loaded via `AssetSource`, which prepends `assets/`).
const String defaultAlertChimeAssetPath = 'audio/alert_chime.wav';

/// Session mode controlling the device-local default state of the audible
/// chime: ON for shared **Station** tablets, OFF for individual logins.
enum ChimeSessionMode {
  station(
    storageKey: 'kitchen_hero.chime_enabled.station',
    defaultEnabled: true,
  ),
  individual(
    storageKey: 'kitchen_hero.chime_enabled.individual',
    defaultEnabled: false,
  );

  const ChimeSessionMode({
    required this.storageKey,
    required this.defaultEnabled,
  });

  final String storageKey;
  final bool defaultEnabled;
}

/// Device-local preference store for the audible alert chime toggle.
abstract interface class ChimePreferenceStore {
  Future<bool?> readChimeEnabled(ChimeSessionMode mode);

  Future<void> writeChimeEnabled(
    ChimeSessionMode mode, {
    required bool enabled,
  });
}

/// Production [ChimePreferenceStore] backed by `shared_preferences`.
///
/// Falls back cleanly to an in-memory map if `SharedPreferences` is unavailable
/// in headless environments.
class SharedPreferencesChimePreferenceStore implements ChimePreferenceStore {
  final Map<ChimeSessionMode, bool> _fallback = <ChimeSessionMode, bool>{};

  @override
  Future<bool?> readChimeEnabled(ChimeSessionMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(mode.storageKey);
    } on Object {
      return _fallback[mode];
    }
  }

  @override
  Future<void> writeChimeEnabled(
    ChimeSessionMode mode, {
    required bool enabled,
  }) async {
    _fallback[mode] = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(mode.storageKey, enabled);
    } on Object {
      // Ignore platform preference errors in headless/test environments.
    }
  }
}

/// In-memory [ChimePreferenceStore] fake for deterministic Seam 2 tests.
class InMemoryChimePreferenceStore implements ChimePreferenceStore {
  InMemoryChimePreferenceStore({
    Map<ChimeSessionMode, bool>? initialValues,
  }) : _values = Map<ChimeSessionMode, bool>.of(
          initialValues ?? const <ChimeSessionMode, bool>{},
        );

  final Map<ChimeSessionMode, bool> _values;

  @override
  Future<bool?> readChimeEnabled(ChimeSessionMode mode) async => _values[mode];

  @override
  Future<void> writeChimeEnabled(
    ChimeSessionMode mode, {
    required bool enabled,
  }) async {
    _values[mode] = enabled;
  }
}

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

/// Default production [ChimePlayer] backed by the bundled
/// `assets/audio/alert_chime.wav` asset via `audioplayers`.
///
/// Enforces a 2-second playback debounce and silently ignores platform audio
/// errors (including Web browser autoplay rejections before the first user
/// interaction).
class AssetChimePlayer implements ChimePlayer {
  AssetChimePlayer({
    this.assetPath = defaultAlertChimeAssetPath,
    this.debounceDuration = const Duration(seconds: 2),
    Future<void> Function(String assetPath)? playAsset,
  }) : _playAsset = playAsset;

  final String assetPath;
  final Duration debounceDuration;
  final Future<void> Function(String assetPath)? _playAsset;

  AudioPlayer? _player;
  Timer? _debounceTimer;
  bool _isDebounced = false;
  bool _disposed = false;

  @override
  Future<void> play() async {
    if (_disposed || _isDebounced) return;
    _isDebounced = true;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      _isDebounced = false;
    });

    try {
      final customPlay = _playAsset;
      if (customPlay != null) {
        await customPlay(assetPath);
        return;
      }
      final player = _player ??= AudioPlayer();
      await player.stop();
      await player.play(AssetSource(assetPath));
    } on Object {
      // Silently ignore Web browser autoplay blocks prior to user gesture or
      // missing audio plugin implementations in headless environments.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final player = _player;
    _player = null;
    if (player != null) {
      try {
        unawaited(player.dispose());
      } on Object {
        // Ignore teardown errors on already-released platform players.
      }
    }
  }
}

/// Safe default [ChimePlayer] performing no audio I/O.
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
