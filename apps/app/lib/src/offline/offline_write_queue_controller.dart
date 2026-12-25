import 'dart:async';
import 'dart:math' as math;

import 'package:kitchen_hero_app/src/offline/offline_queue_store.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Generates an RFC 4122 version 4 UUID string for `Idempotency-Key` headers.
String generateIdempotencyUuidV4() {
  final random = _createRandom();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;

  String hex(int start, int end) {
    final buffer = StringBuffer();
    for (var i = start; i < end; i++) {
      buffer.write(bytes[i].toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

math.Random _createRandom() {
  try {
    return math.Random.secure();
  } on Object {
    return math.Random();
  }
}

/// Result of executing a queueable operational mutation through
/// [OfflineWriteQueueController.executeOrQueue].
@immutable
class OfflineMutationResult<T> {
  const OfflineMutationResult._({
    this.value,
    this.queuedEntry,
  });

  const OfflineMutationResult.synced(T value) : this._(value: value);

  const OfflineMutationResult.queued(OfflineMutationEntry entry)
      : this._(queuedEntry: entry);

  final T? value;
  final OfflineMutationEntry? queuedEntry;

  bool get isQueued => queuedEntry != null;
  bool get isSynced => queuedEntry == null;
}

/// Notification emitted when a previously queued offline mutation succeeds on
/// replay so active operational views can refresh their server state.
@immutable
class OfflineQueueSyncedEvent {
  const OfflineQueueSyncedEvent({required this.entry});

  final OfflineMutationEntry entry;
}

/// Shell-level controller managing the lightweight local offline write-queue,
/// automatic FIFO replay on WebSocket reconnect, individual `4xx` conflict
/// quarantine, and **Station** expired-PIN re-verification (ADR-0004).
class OfflineWriteQueueController extends ChangeNotifier {
  OfflineWriteQueueController({
    required KitchenHeroTransport transport,
    required OfflineQueueStore store,
    required RealtimeConnectionController realtimeController,
    String Function()? generateIdempotencyKey,
    DateTime Function()? nowUtc,
  })  : _transport = transport,
        _store = store,
        _realtimeController = realtimeController,
        _generateIdempotencyKey =
            generateIdempotencyKey ?? generateIdempotencyUuidV4,
        _nowUtc = nowUtc ?? (() => DateTime.now().toUtc()) {
    _lastRealtimeStatus = _realtimeController.status;
    _realtimeController.addListener(_handleRealtimeStatusChanged);
  }

  final KitchenHeroTransport _transport;
  final OfflineQueueStore _store;
  final RealtimeConnectionController _realtimeController;
  final String Function() _generateIdempotencyKey;
  final DateTime Function() _nowUtc;

  final StreamController<OfflineQueueSyncedEvent> _syncedEventsController =
      StreamController<OfflineQueueSyncedEvent>.broadcast(sync: true);

  final List<OfflineMutationEntry> _allEntries = <OfflineMutationEntry>[];
  final Map<String, String> _actingTokensByStaffId = <String, String>{};

  String? _sessionScope;
  String? _authToken;
  bool _isStationSession = false;
  bool _isDraining = false;
  bool _drainRequestedAgain = false;
  bool _disposed = false;
  RealtimeConnectionStatus _lastRealtimeStatus =
      RealtimeConnectionStatus.disconnected;

  /// Stream of entries that have successfully replayed against the server.
  Stream<OfflineQueueSyncedEvent> get syncedEvents =>
      _syncedEventsController.stream;

  /// Active session scope (`individual:<id>` or `station:<id>`), if any.
  String? get sessionScope => _sessionScope;

  bool get isStationSession => _isStationSession;

  bool get isDraining => _isDraining;

  /// Queued entries belonging to the active session in FIFO order.
  List<OfflineMutationEntry> get entries {
    final scope = _sessionScope;
    if (scope == null) return const <OfflineMutationEntry>[];
    return List<OfflineMutationEntry>.unmodifiable(
      _allEntries.where((entry) => entry.sessionScope == scope),
    );
  }

  int get pendingCount => entries
      .where((entry) => entry.status == OfflineQueueItemStatus.pending)
      .length;

  int get conflictCount => entries
      .where((entry) => entry.status == OfflineQueueItemStatus.conflict)
      .length;

  int get needsPinReverificationCount => entries
      .where(
        (entry) =>
            entry.status == OfflineQueueItemStatus.needsPinReverification,
      )
      .length;

  int get totalCount => entries.length;

  bool get hasPendingOrIssues => totalCount > 0;

  /// Configures the active authenticated session, loads persisted entries from
  /// [OfflineQueueStore], and automatically drains pending entries if the
  /// WebSocket is already connected.
  Future<void> configureSession({
    required String? sessionScope,
    required String? authToken,
    required bool isStationSession,
  }) async {
    if (_disposed) return;

    final scopeChanged = _sessionScope != sessionScope;
    _sessionScope = sessionScope;
    _authToken = authToken;
    _isStationSession = isStationSession;
    if (scopeChanged) {
      _actingTokensByStaffId.clear();
    }

    if (sessionScope == null || authToken == null) {
      notifyListeners();
      return;
    }

    final rawEntries = await _store.readEntries();
    if (_disposed || _sessionScope != sessionScope) return;

    _allEntries
      ..clear()
      ..addAll(_parseStoredEntries(rawEntries));
    notifyListeners();

    if (pendingCount > 0 &&
        _realtimeController.status == RealtimeConnectionStatus.connected) {
      unawaited(drainPending());
    }
  }

  /// Registers a freshly verified acting PIN token for [staffMemberId] on the
  /// active **Station** and resumes any entries paused for PIN re-verification.
  Future<void> registerStationActingToken({
    required String staffMemberId,
    required String actingToken,
    bool autoDrain = true,
  }) async {
    if (_disposed || !_isStationSession) return;
    _actingTokensByStaffId[staffMemberId] = actingToken;

    var resumedAny = false;
    final scope = _sessionScope;
    for (var i = 0; i < _allEntries.length; i++) {
      final entry = _allEntries[i];
      if (entry.sessionScope == scope &&
          entry.actingStaffId == staffMemberId &&
          entry.status == OfflineQueueItemStatus.needsPinReverification) {
        _allEntries[i] = entry.copyWith(
          status: OfflineQueueItemStatus.pending,
          clearLastError: true,
        );
        resumedAny = true;
      }
    }

    if (resumedAny) {
      await _persistEntries();
      notifyListeners();
      if (autoDrain) {
        unawaited(drainPending());
      }
    }
  }

  /// Re-verifies [staffMemberId]'s 4-digit [pin] on the active **Station**,
  /// caches the fresh acting token, and immediately replays paused mutations
  /// for that **Staff Member**.
  Future<StationActingSession> reverifyStationPinAndResume({
    required String staffMemberId,
    required String pin,
  }) async {
    final token = _authToken;
    if (!_isStationSession || token == null) {
      throw const ApiException(
        statusCode: 401,
        error: ApiError(
          code: ApiErrorCodes.stationSessionRequired,
          message: 'An active Station session is required to verify PIN.',
        ),
      );
    }

    final actingSession = await _transport.verifyStationPin(
      deviceToken: token,
      request: VerifyStationPinRequest(
        staffMemberId: staffMemberId,
        pin: pin,
      ),
    );
    await registerStationActingToken(
      staffMemberId: staffMemberId,
      actingToken: actingSession.actingToken,
      autoDrain: false,
    );
    await drainPending();
    return actingSession;
  }

  /// Executes a queueable operational mutation with a generated UUID
  /// `Idempotency-Key`.
  ///
  /// - If the server responds `2xx`, returns [OfflineMutationResult.synced].
  /// - If the call fails due to a transient network/offline or `5xx` error,
  ///   persists the mutation in the local write-queue and returns
  ///   [OfflineMutationResult.queued] so the caller can apply optimistic UI.
  /// - Permanent `4xx` errors on a live request are rethrown directly to the
  ///   caller.
  Future<OfflineMutationResult<T>> executeOrQueue<T>({
    required OfflineMutationOperationType operationType,
    required String endpoint,
    required Map<String, Object?> payload,
    required String summary,
    required Future<T> Function(String idempotencyKey) execute,
    String? actingStaffId,
    String? actingStaffDisplayName,
    String? actingStaffToken,
  }) async {
    final idempotencyKey = _generateIdempotencyKey();
    if (actingStaffId != null &&
        actingStaffToken != null &&
        actingStaffToken.isNotEmpty) {
      _actingTokensByStaffId[actingStaffId] = actingStaffToken;
    }

    try {
      final result = await execute(idempotencyKey);
      return OfflineMutationResult<T>.synced(result);
    } on ApiException catch (error) {
      if (!_isTransientOfflineError(error) || _sessionScope == null) {
        rethrow;
      }
      final entry = await _enqueue(
        idempotencyKey: idempotencyKey,
        operationType: operationType,
        endpoint: endpoint,
        payload: payload,
        summary: summary,
        actingStaffId: actingStaffId,
        actingStaffDisplayName: actingStaffDisplayName,
        lastErrorCode: error.error.code,
        lastErrorMessage: error.error.message,
        lastHttpStatusCode: error.statusCode,
      );
      return OfflineMutationResult<T>.queued(entry);
    } on Exception catch (error) {
      if (_sessionScope == null) {
        rethrow;
      }
      final entry = await _enqueue(
        idempotencyKey: idempotencyKey,
        operationType: operationType,
        endpoint: endpoint,
        payload: payload,
        summary: summary,
        actingStaffId: actingStaffId,
        actingStaffDisplayName: actingStaffDisplayName,
        lastErrorCode: ApiErrorCodes.networkError,
        lastErrorMessage: error.toString(),
      );
      return OfflineMutationResult<T>.queued(entry);
    }
  }

  /// Drains all `pending` entries for the active session in FIFO order.
  ///
  /// - Permanent `4xx` rejections quarantine only the failing entry as
  ///   [OfflineQueueItemStatus.conflict] and continue draining subsequent
  ///   unrelated entries.
  /// - `401 Unauthorized` on a **Station** mutation pauses entries for that
  ///   `actingStaffId` under [OfflineQueueItemStatus.needsPinReverification]
  ///   and continues draining unrelated entries.
  /// - Transient network/`5xx` failures halt the current pass so pending items
  ///   remain queued until reconnect or manual retry.
  Future<void> drainPending() async {
    if (_disposed) return;
    final scope = _sessionScope;
    final authToken = _authToken;
    if (scope == null || authToken == null) return;

    if (_isDraining) {
      _drainRequestedAgain = true;
      return;
    }

    _isDraining = true;
    notifyListeners();

    try {
      do {
        _drainRequestedAgain = false;
        final snapshot = _allEntries
            .where(
              (entry) =>
                  entry.sessionScope == scope &&
                  entry.status == OfflineQueueItemStatus.pending,
            )
            .toList(growable: false);

        for (final entry in snapshot) {
          if (_disposed || _sessionScope != scope) break;

          // Re-check current status in case an earlier item in this pass
          // already paused this actingStaffId for PIN re-verification.
          final currentIndex = _allEntries.indexWhere(
            (e) => e.idempotencyKey == entry.idempotencyKey,
          );
          if (currentIndex == -1) continue;
          final current = _allEntries[currentIndex];
          if (current.status != OfflineQueueItemStatus.pending) continue;

          String? actingToken;
          if (_isStationSession) {
            final staffId = current.actingStaffId;
            actingToken =
                staffId == null ? null : _actingTokensByStaffId[staffId];
            if (actingToken == null || actingToken.isEmpty) {
              await _pauseForPinReverification(
                scope: scope,
                actingStaffId: staffId,
                fallbackEntryKey: current.idempotencyKey,
                errorCode: ApiErrorCodes.tokenExpired,
                errorMessage: 'Acting Staff Member PIN session expired. '
                    'Re-enter your 4-digit PIN to sync.',
              );
              continue;
            }
          }

          try {
            await _replayEntry(
              current,
              authToken: authToken,
              actingToken: actingToken,
            );
            if (_disposed) break;
            _allEntries.removeWhere(
              (e) => e.idempotencyKey == current.idempotencyKey,
            );
            await _persistEntries();
            notifyListeners();
            if (!_syncedEventsController.isClosed) {
              _syncedEventsController.add(
                OfflineQueueSyncedEvent(entry: current),
              );
            }
          } on ApiException catch (error) {
            if (_disposed) break;
            if (_isTransientOfflineError(error)) {
              _updateEntry(
                current.idempotencyKey,
                (e) => e.copyWith(
                  attemptCount: e.attemptCount + 1,
                  lastErrorCode: error.error.code,
                  lastErrorMessage: error.error.message,
                  lastHttpStatusCode: error.statusCode,
                ),
              );
              await _persistEntries();
              notifyListeners();
              break;
            }

            if (error.statusCode == 401) {
              if (_isStationSession) {
                if (current.actingStaffId != null) {
                  _actingTokensByStaffId.remove(current.actingStaffId);
                }
                await _pauseForPinReverification(
                  scope: scope,
                  actingStaffId: current.actingStaffId,
                  fallbackEntryKey: current.idempotencyKey,
                  errorCode: error.error.code,
                  errorMessage: error.error.message,
                );
                continue;
              }
              // On an individual session, keep the item pending and halt this
              // pass so a refreshed access token can replay it cleanly.
              _updateEntry(
                current.idempotencyKey,
                (e) => e.copyWith(
                  attemptCount: e.attemptCount + 1,
                  lastErrorCode: error.error.code,
                  lastErrorMessage: error.error.message,
                  lastHttpStatusCode: error.statusCode,
                ),
              );
              await _persistEntries();
              notifyListeners();
              break;
            }

            // Permanent 4xx conflict: quarantine this entry only so unrelated
            // subsequent queued items continue syncing.
            _updateEntry(
              current.idempotencyKey,
              (e) => e.copyWith(
                status: OfflineQueueItemStatus.conflict,
                attemptCount: e.attemptCount + 1,
                lastErrorCode: error.error.code,
                lastErrorMessage: error.error.message,
                lastHttpStatusCode: error.statusCode,
              ),
            );
            await _persistEntries();
            notifyListeners();
          } on Exception catch (error) {
            if (_disposed) break;
            _updateEntry(
              current.idempotencyKey,
              (e) => e.copyWith(
                attemptCount: e.attemptCount + 1,
                lastErrorCode: ApiErrorCodes.networkError,
                lastErrorMessage: error.toString(),
              ),
            );
            await _persistEntries();
            notifyListeners();
            break;
          }
        }
      } while (_drainRequestedAgain && !_disposed);
    } finally {
      _isDraining = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Retries a single quarantined conflict entry immediately.
  Future<void> retryEntry(String idempotencyKey) async {
    if (_disposed) return;
    final updated = _updateEntry(
      idempotencyKey,
      (e) => e.copyWith(
        status: OfflineQueueItemStatus.pending,
        clearLastError: true,
      ),
    );
    if (!updated) return;
    await _persistEntries();
    notifyListeners();
    await drainPending();
  }

  /// Discards a single entry from the local queue.
  Future<void> discardEntry(String idempotencyKey) async {
    if (_disposed) return;
    final before = _allEntries.length;
    _allEntries.removeWhere((e) => e.idempotencyKey == idempotencyKey);
    if (_allEntries.length == before) return;
    await _persistEntries();
    notifyListeners();
  }

  /// Discards all `needsPinReverification` entries for [actingStaffId] in the
  /// active session.
  Future<void> discardPausedEntriesForStaff(String actingStaffId) async {
    if (_disposed) return;
    final scope = _sessionScope;
    final before = _allEntries.length;
    _allEntries.removeWhere(
      (e) =>
          e.sessionScope == scope &&
          e.actingStaffId == actingStaffId &&
          e.status == OfflineQueueItemStatus.needsPinReverification,
    );
    if (_allEntries.length == before) return;
    await _persistEntries();
    notifyListeners();
  }

  Future<OfflineMutationEntry> _enqueue({
    required String idempotencyKey,
    required OfflineMutationOperationType operationType,
    required String endpoint,
    required Map<String, Object?> payload,
    required String summary,
    String? actingStaffId,
    String? actingStaffDisplayName,
    String? lastErrorCode,
    String? lastErrorMessage,
    int? lastHttpStatusCode,
  }) async {
    final entry = OfflineMutationEntry(
      idempotencyKey: idempotencyKey,
      operationType: operationType,
      endpoint: endpoint,
      payload: payload,
      queuedAtUtc: _nowUtc().toUtc(),
      sessionScope: _sessionScope!,
      actingStaffId: actingStaffId,
      actingStaffDisplayName: actingStaffDisplayName,
      summary: summary,
      attemptCount: 1,
      lastErrorCode: lastErrorCode,
      lastErrorMessage: lastErrorMessage,
      lastHttpStatusCode: lastHttpStatusCode,
    );
    _allEntries.add(entry);
    await _persistEntries();
    notifyListeners();
    return entry;
  }

  Future<void> _pauseForPinReverification({
    required String scope,
    required String? actingStaffId,
    required String fallbackEntryKey,
    required String errorCode,
    required String errorMessage,
  }) async {
    for (var i = 0; i < _allEntries.length; i++) {
      final item = _allEntries[i];
      final matches = actingStaffId != null
          ? (item.sessionScope == scope &&
              item.actingStaffId == actingStaffId &&
              item.status == OfflineQueueItemStatus.pending)
          : item.idempotencyKey == fallbackEntryKey;
      if (matches) {
        _allEntries[i] = item.copyWith(
          status: OfflineQueueItemStatus.needsPinReverification,
          attemptCount: item.attemptCount + 1,
          lastErrorCode: errorCode,
          lastErrorMessage: errorMessage,
          lastHttpStatusCode: 401,
        );
      }
    }
    await _persistEntries();
    notifyListeners();
  }

  bool _updateEntry(
    String idempotencyKey,
    OfflineMutationEntry Function(OfflineMutationEntry entry) transform,
  ) {
    final index =
        _allEntries.indexWhere((e) => e.idempotencyKey == idempotencyKey);
    if (index == -1) return false;
    _allEntries[index] = transform(_allEntries[index]);
    return true;
  }

  Future<void> _replayEntry(
    OfflineMutationEntry entry, {
    required String authToken,
    required String? actingToken,
  }) async {
    final payload = entry.payload;
    switch (entry.operationType) {
      case OfflineMutationOperationType.updateChecklistRunItem:
        await _transport.updateChecklistRunItem(
          token: authToken,
          runId: payload['runId']! as String,
          itemId: payload['itemId']! as String,
          request: UpdateChecklistRunItemRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.acknowledgeRemovedPackItem:
        await _transport.acknowledgeRemovedPackItem(
          token: authToken,
          orderId: payload['orderId']! as String,
          packItemId: payload['packItemId']! as String,
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.updateKitchenReadiness:
        await _transport.updateKitchenReadiness(
          token: authToken,
          orderId: payload['orderId']! as String,
          request: UpdateKitchenReadinessRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.resolvePackItem:
        await _transport.resolvePackItem(
          token: authToken,
          orderId: payload['orderId']! as String,
          packItemId: payload['packItemId']! as String,
          request: ResolvePackItemRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.markOrderPacked:
        await _transport.markOrderPacked(
          token: authToken,
          orderId: payload['orderId']! as String,
          request: MarkOrderPackedRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.recordClientPickup:
        await _transport.recordClientPickup(
          token: authToken,
          orderId: payload['orderId']! as String,
          request: RecordClientPickupRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          actingStaffToken: actingToken,
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.startDeliveryTrip:
        await _transport.startDeliveryTrip(
          accessToken: authToken,
          request: StartDeliveryTripRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.startAssignedTrip:
        await _transport.startAssignedTrip(
          accessToken: authToken,
          tripId: payload['tripId']! as String,
          request: StartAssignedTripRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.updateTripStop:
        await _transport.updateTripStop(
          accessToken: authToken,
          tripId: payload['tripId']! as String,
          stopId: payload['stopId']! as String,
          request: UpdateTripStopRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.startNonDeliveryTrip:
        await _transport.startNonDeliveryTrip(
          accessToken: authToken,
          request: StartNonDeliveryTripRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          idempotencyKey: entry.idempotencyKey,
        );
      case OfflineMutationOperationType.parkTrip:
        await _transport.parkTrip(
          accessToken: authToken,
          tripId: payload['tripId']! as String,
          request: ParkTripRequest.fromJson(
            Map<String, Object?>.from(
              payload['request']! as Map<Object?, Object?>,
            ),
          ),
          idempotencyKey: entry.idempotencyKey,
        );
    }
  }

  void _handleRealtimeStatusChanged() {
    final nextStatus = _realtimeController.status;
    final becameConnected = nextStatus == RealtimeConnectionStatus.connected &&
        _lastRealtimeStatus != RealtimeConnectionStatus.connected;
    _lastRealtimeStatus = nextStatus;

    if (becameConnected && pendingCount > 0) {
      unawaited(drainPending());
    }
  }

  Future<void> _persistEntries() async {
    await _store.writeEntries(
      _allEntries.map((e) => e.toJson()).toList(growable: false),
    );
  }

  List<OfflineMutationEntry> _parseStoredEntries(
    List<Map<String, Object?>> rawEntries,
  ) {
    final parsed = <OfflineMutationEntry>[];
    for (final raw in rawEntries) {
      try {
        parsed.add(OfflineMutationEntry.fromJson(raw));
      } on Object {
        // Ignore malformed legacy/corrupt entries rather than crashing startup.
      }
    }
    return parsed;
  }

  static bool _isTransientOfflineError(ApiException error) {
    if (error.error.code == ApiErrorCodes.networkError) return true;
    if (error.statusCode == 0) return true;
    if (error.statusCode >= 500) return true;
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _realtimeController.removeListener(_handleRealtimeStatusChanged);
    unawaited(_syncedEventsController.close());
    super.dispose();
  }
}

/// Shell-level scope exposing [OfflineWriteQueueController] to descendant
/// navigation shells, indicators, and operational workspaces.
class OfflineWriteQueueScope
    extends InheritedNotifier<OfflineWriteQueueController> {
  const OfflineWriteQueueScope({
    required OfflineWriteQueueController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static OfflineWriteQueueController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<OfflineWriteQueueScope>()
        ?.notifier;
  }

  static OfflineWriteQueueController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(
      controller != null,
      'No OfflineWriteQueueScope found in widget tree.',
    );
    return controller!;
  }
}
