import 'dart:convert';

import 'package:material_ui/material_ui.dart';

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
    final decoded = jsonDecode(_serialized);
    if (decoded is! List<Object?>) {
      return const <Map<String, Object?>>[];
    }
    return decoded
        .map(
          (item) => Map<String, Object?>.from(item! as Map<Object?, Object?>),
        )
        .toList(growable: false);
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
