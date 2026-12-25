import 'dart:async';

import 'package:kitchen_hero_app/src/checklists/checklist_time_formatting.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_acting_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Live **Catering Production Queue** shared by individual Kitchen sessions
/// and paired Kitchen **Stations**.
///
/// Displays active `scheduled` and `in_prep` **Catering Orders** ordered
/// chronologically by earliest pending Cold/Hot target ready time, with
/// glove-friendly (`>= 56px`) **Cold Ready**, **Hot Ready**, **Undo**, and
/// **Delay ETA** actions and live WebSocket synchronization.
class KitchenCateringQueueView extends StatefulWidget {
  const KitchenCateringQueueView({
    required this.transport,
    required this.authToken,
    this.actingStaffToken,
    this.readOnly = false,
    this.shrinkWrap = false,
    this.onInteractionBlocked,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final bool readOnly;
  final bool shrinkWrap;
  final VoidCallback? onInteractionBlocked;

  @override
  State<KitchenCateringQueueView> createState() =>
      _KitchenCateringQueueViewState();
}

class _KitchenCateringQueueViewState extends State<KitchenCateringQueueView> {
  List<CateringOrderDetail> _orders = const <CateringOrderDetail>[];
  bool _loading = true;
  String? _errorMessage;
  final Set<(String, KitchenReadinessZone)> _busyKeys =
      <(String, KitchenReadinessZone)>{};

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;
  OfflineWriteQueueController? _offlineQueueController;
  StreamSubscription<OfflineQueueSyncedEvent>? _offlineSyncedSubscription;

  @override
  void initState() {
    super.initState();
    unawaited(_loadQueue(showSpinner: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextController = RealtimeConnectionScope.maybeOf(context);
    if (!identical(nextController, _realtimeController)) {
      unawaited(_realtimeSubscription?.cancel());
      _realtimeSubscription = null;
      _realtimeController = nextController;
      if (nextController != null) {
        _realtimeSubscription = nextController.events.listen(_handleEvent);
      }
    }
    final nextQueue = OfflineWriteQueueScope.maybeOf(context);
    if (!identical(nextQueue, _offlineQueueController)) {
      unawaited(_offlineSyncedSubscription?.cancel());
      _offlineSyncedSubscription = null;
      _offlineQueueController = nextQueue;
      if (nextQueue != null) {
        _offlineSyncedSubscription = nextQueue.syncedEvents.listen((event) {
          if (!mounted) return;
          if (event.entry.operationType ==
              OfflineMutationOperationType.updateKitchenReadiness) {
            unawaited(_loadQueue(showSpinner: false));
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant KitchenCateringQueueView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authToken != widget.authToken ||
        oldWidget.transport != widget.transport) {
      unawaited(_loadQueue(showSpinner: true));
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    unawaited(_offlineSyncedSubscription?.cancel());
    _offlineSyncedSubscription = null;
    super.dispose();
  }

  void _handleEvent(RealtimeEventEnvelope event) {
    if (!mounted) return;
    if (event.topic == EventTopic.orders) {
      unawaited(_loadQueue(showSpinner: false));
    }
  }

  Future<void> _loadQueue({required bool showSpinner}) async {
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final listResponse = await widget.transport.listCateringOrders(
        token: widget.authToken,
      );
      final activeSummaries = listResponse.orders
          .where(
            (order) =>
                order.status == CateringOrderStatus.scheduled ||
                order.status == CateringOrderStatus.inPrep,
          )
          .toList(growable: false);

      final details = await Future.wait(
        activeSummaries.map(
          (summary) => widget.transport.fetchCateringOrder(
            token: widget.authToken,
            orderId: summary.id,
          ),
        ),
      );
      details.sort(_compareQueueOrders);

      if (!mounted) return;
      setState(() {
        _orders = details;
        _loading = false;
        _errorMessage = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Unable to load the Kitchen Catering Queue right now.';
      });
    }
  }

  Future<void> _submitReadiness({
    required CateringOrderDetail detail,
    required KitchenReadinessZone zone,
    required KitchenReadinessAction action,
    DateTime? etaAtUtc,
    String? delayReason,
  }) async {
    if (widget.readOnly) {
      widget.onInteractionBlocked?.call();
      return;
    }

    final busyKey = (detail.order.id, zone);
    setState(() {
      _busyKeys.add(busyKey);
      _errorMessage = null;
    });

    try {
      final request = UpdateKitchenReadinessRequest(
        zone: zone,
        action: action,
        etaAtUtc: etaAtUtc,
        delayReason: delayReason,
      );
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType: OfflineMutationOperationType.updateKitchenReadiness,
          endpoint:
              'POST ${cateringOrderKitchenReadinessPath(detail.order.id)}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'request': request.toJson(),
          },
          summary: 'Kitchen ${zone.wireValue} ${action.wireValue} — '
              '${detail.order.orderNumber}',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.updateKitchenReadiness(
            token: widget.authToken,
            orderId: detail.order.id,
            actingStaffToken: widget.actingStaffToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.updateKitchenReadiness(
          token: widget.authToken,
          orderId: detail.order.id,
          actingStaffToken: widget.actingStaffToken,
          request: request,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyKeys.remove(busyKey));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Saved offline — queued for sync.'),
          ),
        );
        return;
      }
      final updated = result.value!;
      setState(() {
        _busyKeys.remove(busyKey);
        final next = _orders
            .map((o) => o.order.id == updated.order.id ? updated : o)
            .toList(growable: false)
          ..sort(_compareQueueOrders);
        _orders = next;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyKeys.remove(busyKey);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyKeys.remove(busyKey);
        _errorMessage = 'Unable to update Kitchen readiness right now.';
      });
    }
  }

  Future<void> _handleDelayTap({
    required CateringOrderDetail detail,
    required KitchenReadinessZone zone,
  }) async {
    if (widget.readOnly) {
      widget.onInteractionBlocked?.call();
      return;
    }

    final baseTimeUtc = zone == KitchenReadinessZone.cold
        ? (detail.order.coldEtaAtUtc ?? detail.order.coldReadyTargetAtUtc)
        : (detail.order.hotEtaAtUtc ?? detail.order.hotReadyTargetAtUtc);
    final existingReason = zone == KitchenReadinessZone.cold
        ? detail.order.coldDelayReason
        : detail.order.hotDelayReason;

    final result = await showDialog<({DateTime etaAtUtc, String? reason})>(
      context: context,
      builder: (context) => _DelayEtaDialog(
        orderNumber: detail.order.orderNumber,
        clientName: detail.order.clientName,
        zone: zone,
        baseTimeUtc: baseTimeUtc,
        initialReason: existingReason,
      ),
    );
    if (result == null || !mounted) return;

    await _submitReadiness(
      detail: detail,
      zone: zone,
      action: KitchenReadinessAction.delayEta,
      etaAtUtc: result.etaAtUtc,
      delayReason: result.reason,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = Column(
      key: const Key('kitchen_catering_queue_view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
      children: <Widget>[
        _buildHeader(theme),
        if (_errorMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _errorMessage!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_orders.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No active scheduled or in-prep Catering Orders in the '
                'production queue right now.',
                style: theme.textTheme.bodyLarge,
              ),
            ),
          )
        else
          ..._orders.map(
            (detail) => Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _buildOrderCard(theme, detail),
            ),
          ),
      ],
    );

    if (widget.shrinkWrap) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: body,
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: body,
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final actionButton = widget.readOnly && widget.onInteractionBlocked != null
        ? FilledButton.icon(
            key: const Key('kitchen_catering_queue_pin_prompt_button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(220, 56),
            ),
            onPressed: widget.onInteractionBlocked,
            icon: const Icon(Icons.pin_outlined),
            label: const Text('Verify PIN to Update Readiness'),
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(128, 56),
            ),
            onPressed: _loading ? null : () => _loadQueue(showSpinner: false),
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh'),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.local_fire_department_outlined,
                size: 28,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Catering Production Queue',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.readOnly
                        ? 'Read-only preview — tap any action or Verify PIN '
                            'to signal Cold/Hot Ready or Delay ETA.'
                        : 'Ordered chronologically by earliest pending '
                            'Cold/Hot target ready time.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            actionButton,
          ],
        ),
      ],
    );
  }

  Widget _buildOrderCard(ThemeData theme, CateringOrderDetail detail) {
    final order = detail.order;
    final allDietaryTags = _collectUniqueDietaryTags(detail);

    return Card(
      key: Key('kitchen_queue_order_${order.id}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  order.clientName,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Chip(
                  label: Text(order.orderNumber),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(order.status.displayName),
                  backgroundColor: order.status == CateringOrderStatus.inPrep
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(
                    '${order.fulfillmentType.displayName} • '
                    'Handoff ${formatUtcClock(order.handoffAtUtc)}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if (allDietaryTags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: allDietaryTags
                    .map(
                      (tag) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 16,
                              color: theme.colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              tag,
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
            if (order.specialInstructions != null &&
                order.specialInstructions!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Instructions: ${order.specialInstructions!}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Menu Items',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            ...detail.lines.map(
              (line) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${line.quantity} × ${line.menuItemName}',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (line.specialInstructions != null &&
                        line.specialInstructions!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 12, top: 2),
                        child: Text(
                          'Note: ${line.specialInstructions!}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Divider(height: 1),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: <Widget>[
                _buildZoneControl(
                  theme: theme,
                  detail: detail,
                  zone: KitchenReadinessZone.cold,
                  targetAtUtc: order.coldReadyTargetAtUtc,
                  readyAtUtc: order.coldReadyAtUtc,
                  etaAtUtc: order.coldEtaAtUtc,
                  delayReason: order.coldDelayReason,
                ),
                _buildZoneControl(
                  theme: theme,
                  detail: detail,
                  zone: KitchenReadinessZone.hot,
                  targetAtUtc: order.hotReadyTargetAtUtc,
                  readyAtUtc: order.hotReadyAtUtc,
                  etaAtUtc: order.hotEtaAtUtc,
                  delayReason: order.hotDelayReason,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildZoneControl({
    required ThemeData theme,
    required CateringOrderDetail detail,
    required KitchenReadinessZone zone,
    required DateTime targetAtUtc,
    required DateTime? readyAtUtc,
    required DateTime? etaAtUtc,
    required String? delayReason,
  }) {
    final orderId = detail.order.id;
    final zoneKey = zone.wireValue;
    final zoneLabel = zone.displayName;
    final isReady = readyAtUtc != null;
    final isDelayed = !isReady && etaAtUtc != null;
    final isBusy = _busyKeys.contains((orderId, zone));

    final Color statusBg;
    final Color statusFg;
    final String statusText;
    if (isReady) {
      statusBg = const Color(0xFFD7F3DC);
      statusFg = const Color(0xFF14532D);
      statusText = '$zoneLabel Ready';
    } else if (isDelayed) {
      statusBg = const Color(0xFFFEF3C7);
      statusFg = const Color(0xFF92400E);
      statusText = 'Delayed ETA ${formatUtcClock(etaAtUtc)}';
    } else {
      statusBg = theme.colorScheme.surfaceContainerHighest;
      statusFg = theme.colorScheme.onSurfaceVariant;
      statusText = '$zoneLabel Pending';
    }

    return Container(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                zone == KitchenReadinessZone.cold
                    ? Icons.ac_unit
                    : Icons.local_fire_department,
                size: 20,
                color: zone == KitchenReadinessZone.cold
                    ? Colors.blue.shade700
                    : Colors.deepOrange.shade700,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$zoneLabel Target: ${formatUtcClock(targetAtUtc)}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: statusBg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              isReady
                  ? '$statusText (${formatUtcClock(readyAtUtc)})'
                  : statusText,
              style: theme.textTheme.labelLarge?.copyWith(
                color: statusFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (isDelayed &&
              delayReason != null &&
              delayReason.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Reason: $delayReason',
              style: theme.textTheme.bodySmall?.copyWith(
                color: statusFg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              if (!isReady) ...<Widget>[
                FilledButton.icon(
                  key: Key('kitchen_${zoneKey}_ready_$orderId'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(148, 56),
                  ),
                  onPressed: isBusy
                      ? null
                      : () => _submitReadiness(
                            detail: detail,
                            zone: zone,
                            action: KitchenReadinessAction.markReady,
                          ),
                  icon: const Icon(Icons.check_circle_outline),
                  label: Text('$zoneLabel Ready'),
                ),
                OutlinedButton.icon(
                  key: Key('kitchen_${zoneKey}_delay_$orderId'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(136, 56),
                  ),
                  onPressed: isBusy
                      ? null
                      : () => _handleDelayTap(detail: detail, zone: zone),
                  icon: const Icon(Icons.schedule),
                  label: const Text('Delay ETA'),
                ),
              ] else
                OutlinedButton.icon(
                  key: Key('kitchen_${zoneKey}_undo_$orderId'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(160, 56),
                  ),
                  onPressed: isBusy
                      ? null
                      : () => _submitReadiness(
                            detail: detail,
                            zone: zone,
                            action: KitchenReadinessAction.undoReady,
                          ),
                  icon: const Icon(Icons.undo),
                  label: Text('Undo $zoneLabel Ready'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DelayEtaDialog extends StatefulWidget {
  const _DelayEtaDialog({
    required this.orderNumber,
    required this.clientName,
    required this.zone,
    required this.baseTimeUtc,
    this.initialReason,
  });

  final String orderNumber;
  final String clientName;
  final KitchenReadinessZone zone;
  final DateTime baseTimeUtc;
  final String? initialReason;

  @override
  State<_DelayEtaDialog> createState() => _DelayEtaDialogState();
}

class _DelayEtaDialogState extends State<_DelayEtaDialog> {
  late final TextEditingController _reasonController;
  late final TextEditingController _customTimeController;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _reasonController = TextEditingController(text: widget.initialReason ?? '');
    final defaultCustom = widget.baseTimeUtc.toUtc().add(
          const Duration(minutes: 30),
        );
    final hh = defaultCustom.hour.toString().padLeft(2, '0');
    final mm = defaultCustom.minute.toString().padLeft(2, '0');
    _customTimeController = TextEditingController(text: '$hh:$mm');
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _customTimeController.dispose();
    super.dispose();
  }

  void _submitEta(DateTime etaAtUtc) {
    final reason = _reasonController.text.trim();
    Navigator.of(context).pop(
      (
        etaAtUtc: etaAtUtc.toUtc(),
        reason: reason.isEmpty ? null : reason,
      ),
    );
  }

  DateTime? _parseCustomEta(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final baseUtc = widget.baseTimeUtc.toUtc();
    if (trimmed.contains(':')) {
      final parts = trimmed.split(':');
      if (parts.length != 2) return null;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null ||
          minute == null ||
          hour < 0 ||
          hour > 23 ||
          minute < 0 ||
          minute > 59) {
        return null;
      }
      return DateTime.utc(
        baseUtc.year,
        baseUtc.month,
        baseUtc.day,
        hour,
        minute,
      );
    }
    final normalizedOffset =
        trimmed.startsWith('+') ? trimmed.substring(1) : trimmed;
    final minutes = int.tryParse(normalizedOffset);
    if (minutes == null || minutes <= 0) return null;
    return baseUtc.add(Duration(minutes: minutes));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plus15Utc = widget.baseTimeUtc.toUtc().add(
          const Duration(minutes: 15),
        );

    return AlertDialog(
      key: const Key('kitchen_delay_eta_dialog'),
      title: Text(
        'Log ${widget.zone.displayName} Delay ETA • ${widget.orderNumber}',
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '${widget.clientName} — current target '
                '${formatUtcClock(widget.baseTimeUtc)}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('kitchen_delay_eta_reason_field'),
                controller: _reasonController,
                decoration: const InputDecoration(
                  labelText: 'Delay Reason (optional)',
                  hintText: 'e.g., Oven batch running behind',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('kitchen_delay_eta_plus_15m_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                ),
                onPressed: () => _submitEta(plus15Utc),
                icon: const Icon(Icons.more_time),
                label: Text('+15m (${formatUtcClock(plus15Utc)})'),
              ),
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('kitchen_delay_eta_custom_time_field'),
                      controller: _customTimeController,
                      decoration: InputDecoration(
                        labelText: 'Revised Time (HH:MM UTC or +min)',
                        hintText: '17:45 or +25',
                        errorText: _validationError,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    key: const Key('kitchen_delay_eta_custom_submit_button'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(148, 56),
                    ),
                    onPressed: () {
                      final parsed = _parseCustomEta(
                        _customTimeController.text,
                      );
                      if (parsed == null) {
                        setState(() {
                          _validationError = 'Enter HH:MM (UTC) or +minutes.';
                        });
                        return;
                      }
                      _submitEta(parsed);
                    },
                    child: const Text('Set Custom ETA'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(96, 56)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

int _compareQueueOrders(CateringOrderDetail a, CateringOrderDetail b) {
  final aAllReady = a.order.isColdReady && a.order.isHotReady;
  final bAllReady = b.order.isColdReady && b.order.isHotReady;
  if (aAllReady != bAllReady) {
    return aAllReady ? 1 : -1;
  }
  final targetCmp = a.order.earliestPendingReadyTargetAtUtc
      .compareTo(b.order.earliestPendingReadyTargetAtUtc);
  if (targetCmp != 0) return targetCmp;
  final handoffCmp = a.order.handoffAtUtc.compareTo(b.order.handoffAtUtc);
  if (handoffCmp != 0) return handoffCmp;
  return a.order.orderNumber.compareTo(b.order.orderNumber);
}

List<String> _collectUniqueDietaryTags(CateringOrderDetail detail) {
  final seen = <String>{};
  final tags = <String>[];
  void addAll(List<String> source) {
    for (final raw in source) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed.toLowerCase())) {
        tags.add(trimmed);
      }
    }
  }

  addAll(detail.order.dietaryTags);
  for (final line in detail.lines) {
    addAll(line.dietaryTags);
  }
  return tags;
}
