import 'dart:async';

import 'package:kitchen_hero_app/src/catering/add_ad_hoc_pack_item_dialog.dart';
import 'package:kitchen_hero_app/src/catering/client_pickup_dialog.dart';
import 'package:kitchen_hero_app/src/checklists/checklist_time_formatting.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_acting_controller.dart';
import 'package:kitchen_hero_app/src/widgets/tablet_controls.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Live **Packaging** board shared by individual Packaging sessions and paired
/// Packaging **Stations**.
///
/// Splits active **Catering Orders** chronologically into **Active Today** and
/// **Advance Prep (Tomorrow+)** (evaluated in the bistro's local timezone),
/// supports `Dry`/`Cold`/`Hot` zone and `Advance`/`Day-of` horizon filters,
/// surfaces live Kitchen readiness and Delay ETA badges, mid-flight delta
/// alerts, structured on-screen **Label Instructions** (`Box X of Y`), ad-hoc
/// **Pack Item** creation, **Variance** logging, and **`Packed`** completion.
class PackagingBoardView extends StatefulWidget {
  const PackagingBoardView({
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
  State<PackagingBoardView> createState() => _PackagingBoardViewState();
}

class _PackagingBoardViewState extends State<PackagingBoardView> {
  List<CateringOrderDetail> _orders = const <CateringOrderDetail>[];
  String _bistroLocalDate = '';
  bool _loading = true;
  String? _errorMessage;
  String? _liveAlertBanner;

  PackZone? _selectedZone;
  PackPrepHorizon? _selectedHorizon;

  final Set<String> _expandedLabelItemIds = <String>{};
  final Set<String> _busyOrderIds = <String>{};
  final Set<String> _busyItemIds = <String>{};

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;
  OfflineWriteQueueController? _offlineQueueController;
  StreamSubscription<OfflineQueueSyncedEvent>? _offlineSyncedSubscription;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBoard(showSpinner: true));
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
          switch (event.entry.operationType) {
            case OfflineMutationOperationType.resolvePackItem:
            case OfflineMutationOperationType.acknowledgeRemovedPackItem:
            case OfflineMutationOperationType.markOrderPacked:
            case OfflineMutationOperationType.recordClientPickup:
              unawaited(_loadBoard(showSpinner: false));
            case OfflineMutationOperationType.updateChecklistRunItem:
            case OfflineMutationOperationType.updateKitchenReadiness:
            case OfflineMutationOperationType.startDeliveryTrip:
            case OfflineMutationOperationType.startAssignedTrip:
            case OfflineMutationOperationType.updateTripStop:
            case OfflineMutationOperationType.startNonDeliveryTrip:
            case OfflineMutationOperationType.parkTrip:
              break;
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant PackagingBoardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authToken != widget.authToken ||
        oldWidget.transport != widget.transport) {
      unawaited(_loadBoard(showSpinner: true));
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
    if (event.topic == EventTopic.packaging ||
        event.topic == EventTopic.orders ||
        event.topic == EventTopic.trips ||
        event.topic == EventTopic.alerts) {
      if (event.eventType == RealtimeEventTypes.orderMidFlightEdited ||
          event.eventType == RealtimeEventTypes.alertOrderMidFlightEdited) {
        final orderNumber = event.payload['orderNumber'] as String?;
        final clientName = event.payload['clientName'] as String?;
        final label = orderNumber != null && clientName != null
            ? '$orderNumber ($clientName)'
            : 'An active Catering Order';
        setState(() {
          _liveAlertBanner =
              'Mid-flight update on $label — review reopened Pack Items '
              'before sealing containers.';
        });
      }
      unawaited(_loadBoard(showSpinner: false));
    }
  }

  Future<void> _loadBoard({required bool showSpinner}) async {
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
          .where((order) => order.status.isOperationalActive)
          .toList(growable: false);

      final details = await Future.wait(
        activeSummaries.map(
          (summary) => widget.transport.fetchCateringOrder(
            token: widget.authToken,
            orderId: summary.id,
          ),
        ),
      );
      details.sort(_compareChronological);

      if (!mounted) return;
      setState(() {
        _orders = details;
        _bistroLocalDate = listResponse.bistroLocalDate;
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
        _errorMessage = 'Unable to load the Packaging Board right now.';
      });
    }
  }

  bool _requireWritable() {
    if (widget.readOnly) {
      widget.onInteractionBlocked?.call();
      return false;
    }
    return true;
  }

  void _replaceOrderDetail(CateringOrderDetail updated) {
    final next = _orders
        .map((o) => o.order.id == updated.order.id ? updated : o)
        .toList(growable: false)
      ..sort(_compareChronological);
    _orders = next;
  }

  Future<void> _handlePackItem({
    required CateringOrderDetail detail,
    required PackItem item,
  }) async {
    if (!_requireWritable()) return;
    setState(() {
      _busyItemIds.add(item.id);
      _errorMessage = null;
    });

    try {
      const request = ResolvePackItemRequest(status: PackItemStatus.packed);
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType: OfflineMutationOperationType.resolvePackItem,
          endpoint:
              'PATCH ${cateringOrderPackItemPath(detail.order.id, item.id)}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'packItemId': item.id,
            'request': request.toJson(),
          },
          summary: 'Pack "${item.componentName}" (${detail.order.orderNumber})',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.resolvePackItem(
            token: widget.authToken,
            orderId: detail.order.id,
            packItemId: item.id,
            actingStaffToken: widget.actingStaffToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.resolvePackItem(
          token: widget.authToken,
          orderId: detail.order.id,
          packItemId: item.id,
          actingStaffToken: widget.actingStaffToken,
          request: request,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyItemIds.remove(item.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        return;
      }
      setState(() {
        _busyItemIds.remove(item.id);
        _replaceOrderDetail(result.value!);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = 'Unable to pack item right now.';
      });
    }
  }

  Future<void> _handleLogVariance({
    required CateringOrderDetail detail,
    required PackItem item,
  }) async {
    if (!_requireWritable()) return;

    final request = await showDialog<ResolvePackItemRequest>(
      context: context,
      builder: (_) => _LogVarianceDialog(
        orderNumber: detail.order.orderNumber,
        componentName: item.componentName,
      ),
    );
    if (request == null || !mounted) return;

    setState(() {
      _busyItemIds.add(item.id);
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType: OfflineMutationOperationType.resolvePackItem,
          endpoint:
              'PATCH ${cateringOrderPackItemPath(detail.order.id, item.id)}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'packItemId': item.id,
            'request': request.toJson(),
          },
          summary:
              'Variance (${request.status.wireValue}) "${item.componentName}"',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.resolvePackItem(
            token: widget.authToken,
            orderId: detail.order.id,
            packItemId: item.id,
            actingStaffToken: widget.actingStaffToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.resolvePackItem(
          token: widget.authToken,
          orderId: detail.order.id,
          packItemId: item.id,
          actingStaffToken: widget.actingStaffToken,
          request: request,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyItemIds.remove(item.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        return;
      }
      setState(() {
        _busyItemIds.remove(item.id);
        _replaceOrderDetail(result.value!);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = 'Unable to log Variance right now.';
      });
    }
  }

  Future<void> _handleAcknowledgeRemoval({
    required CateringOrderDetail detail,
    required PackItem item,
  }) async {
    if (!_requireWritable()) return;

    setState(() {
      _busyItemIds.add(item.id);
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType:
              OfflineMutationOperationType.acknowledgeRemovedPackItem,
          endpoint: 'POST ${cateringOrderPackItemAcknowledgeRemovalPath(
            detail.order.id,
            item.id,
          )}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'packItemId': item.id,
          },
          summary: 'Acknowledge removed "${item.componentName}"',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) =>
              widget.transport.acknowledgeRemovedPackItem(
            token: widget.authToken,
            orderId: detail.order.id,
            packItemId: item.id,
            actingStaffToken: widget.actingStaffToken,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.acknowledgeRemovedPackItem(
          token: widget.authToken,
          orderId: detail.order.id,
          packItemId: item.id,
          actingStaffToken: widget.actingStaffToken,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyItemIds.remove(item.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        return;
      }
      setState(() {
        _busyItemIds.remove(item.id);
        _replaceOrderDetail(result.value!);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyItemIds.remove(item.id);
        _errorMessage = 'Unable to acknowledge removed item right now.';
      });
    }
  }

  Future<void> _handleAddAdHocItem(CateringOrderDetail detail) async {
    if (!_requireWritable()) return;

    final request = await showDialog<CreateAdHocPackItemRequest>(
      context: context,
      builder: (_) => const AddAdHocPackItemDialog(),
    );
    if (request == null || !mounted) return;

    setState(() {
      _busyOrderIds.add(detail.order.id);
      _errorMessage = null;
    });

    try {
      final updated = await widget.transport.addAdHocPackItem(
        token: widget.authToken,
        orderId: detail.order.id,
        actingStaffToken: widget.actingStaffToken,
        request: request,
      );
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _replaceOrderDetail(updated);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = 'Unable to add ad-hoc Pack Item right now.';
      });
    }
  }

  Future<void> _handleMarkOrderPacked(CateringOrderDetail detail) async {
    if (!_requireWritable()) return;

    final request = await showDialog<MarkOrderPackedRequest>(
      context: context,
      builder: (_) => _MarkOrderPackedDialog(
        orderNumber: detail.order.orderNumber,
        clientName: detail.order.clientName,
      ),
    );
    if (request == null || !mounted) return;

    setState(() {
      _busyOrderIds.add(detail.order.id);
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType: OfflineMutationOperationType.markOrderPacked,
          endpoint: 'POST ${cateringOrderPackPath(detail.order.id)}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'request': request.toJson(),
          },
          summary: 'Mark ${detail.order.orderNumber} Packed '
              '(${request.containerCount} containers)',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.markOrderPacked(
            token: widget.authToken,
            orderId: detail.order.id,
            actingStaffToken: widget.actingStaffToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.markOrderPacked(
          token: widget.authToken,
          orderId: detail.order.id,
          actingStaffToken: widget.actingStaffToken,
          request: request,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyOrderIds.remove(detail.order.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        return;
      }
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _replaceOrderDetail(result.value!);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = 'Unable to mark Catering Order Packed right now.';
      });
    }
  }

  Future<void> _handleMarkPickedUp(CateringOrderDetail detail) async {
    if (!_requireWritable()) return;

    final request = await showDialog<RecordClientPickupRequest>(
      context: context,
      builder: (_) => ClientPickupDialog(
        orderNumber: detail.order.orderNumber,
        clientName: detail.order.clientName,
        containerCount: detail.order.packedContainerCount,
      ),
    );
    if (request == null || !mounted) return;

    setState(() {
      _busyOrderIds.add(detail.order.id);
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<CateringOrderDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<CateringOrderDetail>(
          operationType: OfflineMutationOperationType.recordClientPickup,
          endpoint: 'POST ${cateringOrderClientPickupPath(detail.order.id)}',
          payload: <String, Object?>{
            'orderId': detail.order.id,
            'request': request.toJson(),
          },
          summary: 'Client Pickup ${detail.order.orderNumber}',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.recordClientPickup(
            token: widget.authToken,
            orderId: detail.order.id,
            actingStaffToken: widget.actingStaffToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.recordClientPickup(
          token: widget.authToken,
          orderId: detail.order.id,
          actingStaffToken: widget.actingStaffToken,
          request: request,
        );
        result = OfflineMutationResult<CateringOrderDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() => _busyOrderIds.remove(detail.order.id));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        return;
      }
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _orders = _orders
            .where((o) => o.order.id != detail.order.id)
            .toList(growable: false);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyOrderIds.remove(detail.order.id);
        _errorMessage = 'Unable to record Client Pickup Handoff right now.';
      });
    }
  }

  bool _isAdvancePrepOrder(CateringOrderSummary order) {
    if (_bistroLocalDate.isEmpty) return false;
    final orderDate =
        order.handoffLocalDate ?? _formatUtcDate(order.handoffAtUtc);
    return orderDate.compareTo(_bistroLocalDate) > 0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeToday = <CateringOrderDetail>[];
    final advancePrep = <CateringOrderDetail>[];
    for (final detail in _orders) {
      if (_isAdvancePrepOrder(detail.order)) {
        advancePrep.add(detail);
      } else {
        activeToday.add(detail);
      }
    }

    final body = Column(
      key: const Key('packaging_board_view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
      children: <Widget>[
        _buildHeader(theme),
        const SizedBox(height: 12),
        _buildFilters(theme),
        if (_liveAlertBanner != null) ...<Widget>[
          const SizedBox(height: 12),
          Card(
            key: const Key('packaging_live_alert_banner'),
            color: theme.colorScheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.notifications_active_outlined,
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _liveAlertBanner!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 56,
                      minHeight: 56,
                    ),
                    onPressed: () => setState(() => _liveAlertBanner = null),
                    icon: const Icon(Icons.close),
                    tooltip: 'Dismiss alert',
                  ),
                ],
              ),
            ),
          ),
        ],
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
                'No active Catering Orders on the Packaging Board right now.',
                style: theme.textTheme.bodyLarge,
              ),
            ),
          )
        else ...<Widget>[
          _buildSection(
            theme: theme,
            sectionKey: const Key('packaging_section_active_today'),
            title: 'Active Today (${activeToday.length})',
            emptyMessage: 'No active orders scheduled for today.',
            orders: activeToday,
          ),
          const SizedBox(height: 20),
          _buildSection(
            theme: theme,
            sectionKey: const Key('packaging_section_advance_prep'),
            title: 'Advance Prep (Tomorrow+) (${advancePrep.length})',
            emptyMessage: 'No upcoming orders for Advance Prep yet.',
            orders: advancePrep,
          ),
        ],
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
            key: const Key('packaging_board_pin_prompt_button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(220, 56),
            ),
            onPressed: widget.onInteractionBlocked,
            icon: const Icon(Icons.pin_outlined),
            label: const Text('Verify PIN to Pack Items'),
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(128, 56),
            ),
            onPressed: _loading ? null : () => _loadBoard(showSpinner: false),
            icon: const Icon(Icons.refresh),
            label: const Text('Refresh'),
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            Icons.inventory_2_outlined,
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
                'Packaging Board',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 2),
              Text(
                widget.readOnly
                    ? 'Read-only preview — tap any action or Verify PIN to '
                        'pack items, log Variances, or mark orders Packed.'
                    : 'Active Today and Advance Prep (Tomorrow+) Pack Lists '
                        'with live Kitchen readiness and Label Instructions.',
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
    );
  }

  Widget _buildFilters(ThemeData theme) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Text('Zone:', style: theme.textTheme.labelLarge),
        TabletChoiceChip(
          chipKey: const Key('packaging_filter_zone_all'),
          label: 'All Zones',
          selected: _selectedZone == null,
          onSelected: () => setState(() => _selectedZone = null),
        ),
        for (final zone in PackZone.values)
          TabletChoiceChip(
            chipKey: Key('packaging_filter_zone_${zone.wireValue}'),
            label: zone.displayName,
            selected: _selectedZone == zone,
            onSelected: () => setState(() => _selectedZone = zone),
          ),
        const SizedBox(width: 12),
        Text('Horizon:', style: theme.textTheme.labelLarge),
        TabletChoiceChip(
          chipKey: const Key('packaging_filter_horizon_all'),
          label: 'All Horizons',
          selected: _selectedHorizon == null,
          onSelected: () => setState(() => _selectedHorizon = null),
        ),
        for (final horizon in PackPrepHorizon.values)
          TabletChoiceChip(
            chipKey: Key('packaging_filter_horizon_${horizon.wireValue}'),
            label: horizon.displayName,
            selected: _selectedHorizon == horizon,
            onSelected: () => setState(() => _selectedHorizon = horizon),
          ),
      ],
    );
  }

  Widget _buildSection({
    required ThemeData theme,
    required Key sectionKey,
    required String title,
    required String emptyMessage,
    required List<CateringOrderDetail> orders,
  }) {
    return Column(
      key: sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        if (orders.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                emptyMessage,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          ...orders.map(
            (detail) => Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _buildOrderCard(theme, detail),
            ),
          ),
      ],
    );
  }

  Widget _buildOrderCard(ThemeData theme, CateringOrderDetail detail) {
    final order = detail.order;
    final orderBusy = _busyOrderIds.contains(order.id);
    final isEditableStatus = order.status == CateringOrderStatus.scheduled ||
        order.status == CateringOrderStatus.inPrep;

    final unresolvedCount = detail.packItems
        .where(
          (i) =>
              i.status == PackItemStatus.pending ||
              i.status == PackItemStatus.needsUpdate,
        )
        .length;
    final unackedRemovedCount = detail.packItems
        .where(
          (i) => i.status == PackItemStatus.removed && !i.removedAcknowledged,
        )
        .length;
    final canMarkPacked =
        isEditableStatus && unresolvedCount == 0 && unackedRemovedCount == 0;

    final hasMidFlightDelta = detail.packItems.any(
      (i) =>
          i.status == PackItemStatus.needsUpdate ||
          i.isMidFlightAddition ||
          (i.status == PackItemStatus.removed && !i.removedAcknowledged),
    );

    final filteredItems = detail.packItems.where((item) {
      if (_selectedZone != null && item.zone != _selectedZone) return false;
      if (_selectedHorizon != null && item.prepHorizon != _selectedHorizon) {
        return false;
      }
      return true;
    }).toList(growable: false);

    final nonRemovedItems = detail.packItems
        .where((i) => i.status != PackItemStatus.removed)
        .toList(growable: false);
    final totalBoxes = nonRemovedItems.isEmpty ? 1 : nonRemovedItems.length;

    return Card(
      key: Key('packaging_order_${order.id}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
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
                  key: Key('packaging_order_status_${order.id}'),
                  label: Text(order.status.displayName),
                  backgroundColor: order.status == CateringOrderStatus.packed
                      ? theme.colorScheme.secondaryContainer
                      : order.status == CateringOrderStatus.inPrep
                          ? theme.colorScheme.primaryContainer
                          : theme.colorScheme.surfaceContainerHighest,
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(order.fulfillmentType.displayName),
                  visualDensity: VisualDensity.compact,
                ),
                Text(
                  'Handoff: ${formatUtcClock(order.handoffAtUtc)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _buildKitchenReadinessBadges(theme, order),
            if (order.status == CateringOrderStatus.packed &&
                order.packedContainerCount != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                key: Key('packaging_order_packed_summary_${order.id}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _formatPackedSummary(order),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (order.dietaryTags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: order.dietaryTags
                    .map(
                      (tag) => Chip(
                        avatar: Icon(
                          Icons.warning_amber_rounded,
                          size: 16,
                          color: theme.colorScheme.onErrorContainer,
                        ),
                        label: Text(tag),
                        backgroundColor: theme.colorScheme.errorContainer,
                        labelStyle: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
            if (order.specialInstructions != null &&
                order.specialInstructions!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                'Special Instructions: ${order.specialInstructions}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            if (hasMidFlightDelta) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                key: Key('packaging_mid_flight_banner_${order.id}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Mid-flight order changes detected — check NEW, updated '
                  'delta, or removed Pack Items below.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (order.canRecordClientPickup) ...<Widget>[
              const SizedBox(height: 12),
              FilledButton.icon(
                key: Key('packaging_mark_picked_up_${order.id}'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(196, 56),
                ),
                onPressed: orderBusy
                    ? null
                    : (widget.readOnly
                        ? widget.onInteractionBlocked
                        : () => _handleMarkPickedUp(detail)),
                icon: const Icon(Icons.hail_outlined),
                label: const Text('Mark Picked Up'),
              ),
            ],
            if (isEditableStatus) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: Key('packaging_add_adhoc_${order.id}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(168, 56),
                    ),
                    onPressed:
                        orderBusy ? null : () => _handleAddAdHocItem(detail),
                    icon: const Icon(Icons.add),
                    label: const Text('Add Ad-Hoc Item'),
                  ),
                  FilledButton.icon(
                    key: Key('packaging_mark_packed_${order.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(180, 56),
                    ),
                    onPressed: orderBusy
                        ? null
                        : (widget.readOnly
                            ? widget.onInteractionBlocked
                            : (canMarkPacked
                                ? () => _handleMarkOrderPacked(detail)
                                : null)),
                    icon: const Icon(Icons.check_box_outlined),
                    label: const Text('Mark Packed'),
                  ),
                ],
              ),
            ],
            const Divider(height: 24),
            if (filteredItems.isEmpty)
              Text(
                detail.packItems.isEmpty
                    ? 'No Pack Items on this order.'
                    : 'No Pack Items match the active Zone/Horizon filters '
                        '(${detail.packItems.length} total on order).',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              ...filteredItems.map((item) {
                final boxIdx =
                    nonRemovedItems.indexWhere((i) => i.id == item.id);
                return _buildPackItemCard(
                  theme: theme,
                  detail: detail,
                  item: item,
                  boxIndex: boxIdx >= 0 ? boxIdx + 1 : 1,
                  totalBoxes: totalBoxes,
                  isOrderEditable: isEditableStatus,
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildKitchenReadinessBadges(
    ThemeData theme,
    CateringOrderSummary order,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        _buildSingleReadinessBadge(
          theme: theme,
          key: Key('packaging_cold_badge_${order.id}'),
          zoneLabel: 'Cold',
          isReady: order.isColdReady,
          readyAtUtc: order.coldReadyAtUtc,
          etaAtUtc: order.coldEtaAtUtc,
          delayReason: order.coldDelayReason,
          targetAtUtc: order.coldReadyTargetAtUtc,
        ),
        _buildSingleReadinessBadge(
          theme: theme,
          key: Key('packaging_hot_badge_${order.id}'),
          zoneLabel: 'Hot',
          isReady: order.isHotReady,
          readyAtUtc: order.hotReadyAtUtc,
          etaAtUtc: order.hotEtaAtUtc,
          delayReason: order.hotDelayReason,
          targetAtUtc: order.hotReadyTargetAtUtc,
        ),
      ],
    );
  }

  Widget _buildSingleReadinessBadge({
    required ThemeData theme,
    required Key key,
    required String zoneLabel,
    required bool isReady,
    required DateTime? readyAtUtc,
    required DateTime? etaAtUtc,
    required String? delayReason,
    required DateTime targetAtUtc,
  }) {
    if (isReady && readyAtUtc != null) {
      return Chip(
        key: key,
        avatar: const Icon(Icons.check_circle, size: 18, color: Colors.green),
        label: Text('$zoneLabel Ready (${formatUtcClock(readyAtUtc)})'),
        backgroundColor: Colors.green.withValues(alpha: 0.14),
      );
    }
    if (etaAtUtc != null) {
      final reasonText = delayReason != null && delayReason.isNotEmpty
          ? ' • $delayReason'
          : '';
      return Chip(
        key: key,
        avatar: Icon(
          Icons.schedule,
          size: 18,
          color: theme.colorScheme.onErrorContainer,
        ),
        label: Text(
          '$zoneLabel Delay ETA: ${formatUtcClock(etaAtUtc)}$reasonText',
        ),
        backgroundColor: theme.colorScheme.errorContainer,
        labelStyle: TextStyle(color: theme.colorScheme.onErrorContainer),
      );
    }
    return Chip(
      key: key,
      avatar: const Icon(Icons.timer_outlined, size: 18),
      label: Text('$zoneLabel Target: ${formatUtcClock(targetAtUtc)}'),
    );
  }

  Widget _buildPackItemCard({
    required ThemeData theme,
    required CateringOrderDetail detail,
    required PackItem item,
    required int boxIndex,
    required int totalBoxes,
    required bool isOrderEditable,
  }) {
    final isBusy = _busyItemIds.contains(item.id);
    final isRemoved = item.status == PackItemStatus.removed;
    final showLabel = _expandedLabelItemIds.contains(item.id);
    final deltaBadge = item.formattedDeltaBadge;

    return Card(
      key: Key('packaging_item_${item.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      color: isRemoved
          ? theme.colorScheme.surfaceContainerLow
          : item.status == PackItemStatus.needsUpdate
              ? theme.colorScheme.tertiaryContainer.withValues(alpha: 0.35)
              : null,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  '${item.componentName} — ${item.formattedQuantity}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    decoration: isRemoved ? TextDecoration.lineThrough : null,
                  ),
                ),
                Chip(
                  label: Text(item.zone.displayName.toUpperCase()),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(item.prepHorizon.displayName),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  key: Key('packaging_item_status_${item.id}'),
                  label: Text(item.status.displayName),
                  backgroundColor: item.status == PackItemStatus.packed
                      ? Colors.green.withValues(alpha: 0.16)
                      : (item.status == PackItemStatus.shorted ||
                              item.status == PackItemStatus.substituted ||
                              item.status == PackItemStatus.waived)
                          ? theme.colorScheme.errorContainer
                          : null,
                  visualDensity: VisualDensity.compact,
                ),
                if (item.isMidFlightAddition)
                  Chip(
                    key: Key('packaging_item_new_${item.id}'),
                    label: const Text('NEW'),
                    backgroundColor: theme.colorScheme.primaryContainer,
                    visualDensity: VisualDensity.compact,
                  ),
                if (item.isAdHoc)
                  const Chip(
                    label: Text('Ad-Hoc'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (deltaBadge != null) ...<Widget>[
              const SizedBox(height: 6),
              Container(
                key: Key('packaging_item_delta_${item.id}'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  deltaBadge,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (item.dietaryTags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: item.dietaryTags
                    .map(
                      (tag) => Chip(
                        label: Text(tag),
                        backgroundColor: theme.colorScheme.errorContainer,
                        labelStyle: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    )
                    .toList(growable: false),
              ),
            ],
            if (item.packNotes != null &&
                item.packNotes!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text('Pack Notes: ${item.packNotes}'),
            ],
            if (item.lineSpecialInstructions != null &&
                item.lineSpecialInstructions!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text('Line Note: ${item.lineSpecialInstructions}'),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                if (!isRemoved)
                  OutlinedButton.icon(
                    key: Key('packaging_label_toggle_${item.id}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(148, 56),
                    ),
                    onPressed: () {
                      setState(() {
                        if (showLabel) {
                          _expandedLabelItemIds.remove(item.id);
                        } else {
                          _expandedLabelItemIds.add(item.id);
                        }
                      });
                    },
                    icon: const Icon(Icons.label_outline),
                    label:
                        Text(showLabel ? 'Hide Label' : 'Label Instructions'),
                  ),
                if (isOrderEditable && isRemoved && !item.removedAcknowledged)
                  FilledButton.icon(
                    key: Key('packaging_ack_removed_${item.id}'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(168, 56),
                    ),
                    onPressed: isBusy
                        ? null
                        : () => _handleAcknowledgeRemoval(
                              detail: detail,
                              item: item,
                            ),
                    icon: const Icon(Icons.check),
                    label: const Text('Acknowledge'),
                  ),
                if (isOrderEditable && isRemoved && item.removedAcknowledged)
                  const Chip(label: Text('Removal Acknowledged')),
                if (isOrderEditable && !isRemoved) ...<Widget>[
                  if (item.status != PackItemStatus.packed)
                    FilledButton.icon(
                      key: Key('packaging_pack_item_${item.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(156, 56),
                      ),
                      onPressed: isBusy
                          ? null
                          : () => _handlePackItem(detail: detail, item: item),
                      icon: const Icon(Icons.check_circle_outline),
                      label: Text(
                        item.status == PackItemStatus.needsUpdate
                            ? 'Re-confirm Packed'
                            : 'Pack Item',
                      ),
                    ),
                  OutlinedButton.icon(
                    key: Key('packaging_variance_item_${item.id}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(148, 56),
                    ),
                    onPressed: isBusy
                        ? null
                        : () => _handleLogVariance(detail: detail, item: item),
                    icon: const Icon(Icons.report_problem_outlined),
                    label: const Text('Log Variance'),
                  ),
                ],
              ],
            ),
            if (showLabel && !isRemoved) ...<Widget>[
              const SizedBox(height: 12),
              _buildLabelInstructionsCard(
                theme: theme,
                order: detail.order,
                item: item,
                boxIndex: boxIndex,
                totalBoxes: totalBoxes,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLabelInstructionsCard({
    required ThemeData theme,
    required CateringOrderSummary order,
    required PackItem item,
    required int boxIndex,
    required int totalBoxes,
  }) {
    final combinedDietary = <String>{
      ...order.dietaryTags,
      ...item.dietaryTags,
    }.toList(growable: false);

    return Container(
      key: Key('packaging_label_card_${item.id}'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border.all(color: theme.colorScheme.outline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'LABEL INSTRUCTIONS',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                'Box $boxIndex of $totalBoxes',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const Divider(height: 16),
          Text('Client: ${order.clientName}'),
          Text('Order #: ${order.orderNumber}'),
          Text('Item: ${item.componentName}'),
          Text('Quantity / Weight: ${item.formattedQuantity}'),
          Text('Zone: ${item.zone.displayName.toUpperCase()}'),
          if (item.labelTemplate != null && item.labelTemplate!.isNotEmpty)
            Text('Label Guidance: ${item.labelTemplate}'),
          if (combinedDietary.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: combinedDietary
                  .map((tag) => Chip(label: Text(tag)))
                  .toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }
}

int _compareChronological(CateringOrderDetail a, CateringOrderDetail b) {
  final handoffCmp =
      a.order.handoffAtUtc.toUtc().compareTo(b.order.handoffAtUtc.toUtc());
  if (handoffCmp != 0) return handoffCmp;
  return a.order.orderNumber.compareTo(b.order.orderNumber);
}

String _formatUtcDate(DateTime dt) {
  final u = dt.toUtc();
  final y = u.year.toString().padLeft(4, '0');
  final m = u.month.toString().padLeft(2, '0');
  final d = u.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _formatPackedSummary(CateringOrderSummary order) {
  final parts = <String>[
    'Packed: ${order.packedContainerCount} container(s)',
  ];
  final zoneParts = <String>[
    if (order.packedHotContainers != null) '${order.packedHotContainers} Hot',
    if (order.packedColdContainers != null)
      '${order.packedColdContainers} Cold',
    if (order.packedDryContainers != null) '${order.packedDryContainers} Dry',
  ];
  if (zoneParts.isNotEmpty) {
    parts.add('(${zoneParts.join(', ')})');
  }
  return parts.join(' ');
}

class _LogVarianceDialog extends StatefulWidget {
  const _LogVarianceDialog({
    required this.orderNumber,
    required this.componentName,
  });

  final String orderNumber;
  final String componentName;

  @override
  State<_LogVarianceDialog> createState() => _LogVarianceDialogState();
}

class _LogVarianceDialogState extends State<_LogVarianceDialog> {
  VarianceType _type = VarianceType.shorted;
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _subNoteController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _reasonController.dispose();
    _subNoteController.dispose();
    super.dispose();
  }

  void _submit() {
    final request = ResolvePackItemRequest(
      status: _type.toPackItemStatus(),
      reason: _reasonController.text.trim(),
      substitutionNote: _subNoteController.text.trim().isEmpty
          ? null
          : _subNoteController.text.trim(),
    );
    final error = validateResolvePackItemRequest(request);
    if (error != null) {
      setState(() => _validationError = error.message);
      return;
    }
    Navigator.of(context).pop(request);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('packaging_variance_dialog'),
      title: Text('Log Variance — ${widget.componentName}'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('Order ${widget.orderNumber}'),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: VarianceType.values
                    .map(
                      (type) => TabletChoiceChip(
                        chipKey: Key('variance_type_${type.wireValue}'),
                        label: type.displayName,
                        selected: _type == type,
                        onSelected: () => setState(() => _type = type),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('variance_reason_field'),
                controller: _reasonController,
                decoration: const InputDecoration(
                  labelText: 'Reason (required)',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('variance_substitution_note_field'),
                controller: _subNoteController,
                decoration: const InputDecoration(
                  labelText: 'Substitution Note (optional)',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              if (_validationError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _validationError!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        const TabletDialogCancelButton(),
        FilledButton(
          key: const Key('variance_submit_button'),
          style: FilledButton.styleFrom(minimumSize: const Size(140, 56)),
          onPressed: _submit,
          child: const Text('Save Variance'),
        ),
      ],
    );
  }
}

class _MarkOrderPackedDialog extends StatefulWidget {
  const _MarkOrderPackedDialog({
    required this.orderNumber,
    required this.clientName,
  });

  final String orderNumber;
  final String clientName;

  @override
  State<_MarkOrderPackedDialog> createState() => _MarkOrderPackedDialogState();
}

class _MarkOrderPackedDialogState extends State<_MarkOrderPackedDialog> {
  final TextEditingController _totalController = TextEditingController();
  final TextEditingController _hotController = TextEditingController();
  final TextEditingController _coldController = TextEditingController();
  final TextEditingController _dryController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _totalController.dispose();
    _hotController.dispose();
    _coldController.dispose();
    _dryController.dispose();
    super.dispose();
  }

  int? _parseOptionalInt(TextEditingController controller, String label) {
    final trimmed = controller.text.trim();
    if (trimmed.isEmpty) return null;
    final parsed = int.tryParse(trimmed);
    if (parsed == null) {
      throw FormatException('$label must be a whole number.');
    }
    return parsed;
  }

  void _submit() {
    final total = int.tryParse(_totalController.text.trim());
    if (total == null) {
      setState(() => _validationError = 'Enter a valid total container count.');
      return;
    }

    int? hot;
    int? cold;
    int? dry;
    try {
      hot = _parseOptionalInt(_hotController, 'Hot containers');
      cold = _parseOptionalInt(_coldController, 'Cold containers');
      dry = _parseOptionalInt(_dryController, 'Dry containers');
    } on FormatException catch (error) {
      setState(() => _validationError = error.message);
      return;
    }

    final request = MarkOrderPackedRequest(
      containerCount: total,
      hotContainers: hot,
      coldContainers: cold,
      dryContainers: dry,
    );
    final error = validateMarkOrderPackedRequest(request);
    if (error != null) {
      setState(() => _validationError = error.message);
      return;
    }
    Navigator.of(context).pop(request);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('mark_order_packed_dialog'),
      title: Text('Mark ${widget.orderNumber} Packed'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('Client: ${widget.clientName}'),
              const SizedBox(height: 12),
              TextField(
                key: const Key('packed_total_containers_field'),
                controller: _totalController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Total Containers (required, >= 1)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('packed_hot_containers_field'),
                      controller: _hotController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Hot (opt.)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('packed_cold_containers_field'),
                      controller: _coldController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Cold (opt.)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('packed_dry_containers_field'),
                      controller: _dryController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Dry (opt.)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              if (_validationError != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _validationError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        const TabletDialogCancelButton(),
        FilledButton(
          key: const Key('packed_confirm_button'),
          style: FilledButton.styleFrom(minimumSize: const Size(156, 56)),
          onPressed: _submit,
          child: const Text('Confirm Packed'),
        ),
      ],
    );
  }
}
