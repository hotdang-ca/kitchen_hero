import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SharedPreferences storage key for persisted offline operational mutations
/// (ADR-0004).
const String offlineWriteQueueStorageKey =
    'kitchen_hero.offline_write_queue.v1';

/// Injectable persistent storage seam for the lightweight JSON offline
/// operational write-queue (ADR-0004).
abstract interface class OfflineQueueStore {
  /// Reads all persisted mutation entries in FIFO order.
  Future<List<Map<String, Object?>>> readEntries();

  /// Replaces the persisted mutation queue with [entries] in FIFO order.
  Future<void> writeEntries(List<Map<String, Object?>> entries);

  /// Removes all persisted mutation entries.
  Future<void> clear();
}

/// Production [OfflineQueueStore] backed by `shared_preferences`.
///
/// Falls back cleanly to an in-memory JSON snapshot if `SharedPreferences` is
/// unavailable in headless environments.
class SharedPreferencesOfflineQueueStore implements OfflineQueueStore {
  String _fallbackSerialized = '[]';

  @override
  Future<List<Map<String, Object?>>> readEntries() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(offlineWriteQueueStorageKey);
      if (raw == null || raw.isEmpty) {
        return const <Map<String, Object?>>[];
      }
      _fallbackSerialized = raw;
      return _decodeEntries(raw);
    } on Object {
      return _decodeEntries(_fallbackSerialized);
    }
  }

  @override
  Future<void> writeEntries(List<Map<String, Object?>> entries) async {
    final encoded = jsonEncode(entries);
    _fallbackSerialized = encoded;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(offlineWriteQueueStorageKey, encoded);
    } on Object {
      // Ignore platform preference errors in headless/test environments.
    }
  }

  @override
  Future<void> clear() async {
    _fallbackSerialized = '[]';
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(offlineWriteQueueStorageKey);
    } on Object {
      // Ignore platform preference errors in headless/test environments.
    }
  }
}

/// In-memory [OfflineQueueStore] used both as a safe default and as an
/// injectable fake in Seam 2 Flutter widget and flow tests.
///
/// Entries are round-tripped through JSON encoding/decoding on write and read
/// so callers cannot mutate stored state by reference and serialization issues
/// surface immediately in tests.
class InMemoryOfflineQueueStore implements OfflineQueueStore {
  InMemoryOfflineQueueStore({
    List<Map<String, Object?>> initialEntries = const <Map<String, Object?>>[],
  }) : _serialized = jsonEncode(initialEntries);

  String _serialized;

  @override
  Future<List<Map<String, Object?>>> readEntries() async {
    return _decodeEntries(_serialized);
  }

  @override
  Future<void> writeEntries(List<Map<String, Object?>> entries) async {
    _serialized = jsonEncode(entries);
  }

  @override
  Future<void> clear() async {
    _serialized = '[]';
  }
}

List<Map<String, Object?>> _decodeEntries(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List<Object?>) {
      return const <Map<String, Object?>>[];
    }
    return decoded
        .whereType<Map<Object?, Object?>>()
        .map(Map<String, Object?>.from)
        .toList(growable: false);
  } on Object {
    return const <Map<String, Object?>>[];
  }
}

/// Shell-level scope exposing the active [OfflineQueueStore] to descendant
/// views and controllers.
class OfflineQueueStoreScope extends InheritedWidget {
  const OfflineQueueStoreScope({
    required this.store,
    required super.child,
    super.key,
  });

  final OfflineQueueStore store;

  static OfflineQueueStore of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<OfflineQueueStoreScope>();
    assert(scope != null, 'No OfflineQueueStoreScope found in widget tree.');
    return scope!.store;
  }

  static OfflineQueueStore? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<OfflineQueueStoreScope>()
        ?.store;
  }

  @override
  bool updateShouldNotify(covariant OfflineQueueStoreScope oldWidget) {
    return oldWidget.store != store;
  }
}
