import 'package:kitchen_hero_app/src/catering/add_ad_hoc_pack_item_dialog.dart';
import 'package:kitchen_hero_app/src/catering/catering_order_form_dialog.dart';
import 'package:kitchen_hero_app/src/catering/client_pickup_dialog.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Detail dialog showing a **Catering Order**, optional Invoice PDF preview,
/// ordered **Menu Item** lines, generated **Pack List** (including mid-flight
/// delta badges, `NEW` badges, struck-through `removed` items, and ad-hoc Pack
/// Item entry), and `Edit` / `Publish` / `Cancel Order` actions.
class CateringOrderDetailDialog extends StatefulWidget {
  const CateringOrderDetailDialog({
    required this.transport,
    required this.accessToken,
    required this.initialDetail,
    this.defaultColdLeadMinutes = 60,
    this.defaultHotLeadMinutes = 30,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final CateringOrderDetail initialDetail;
  final int defaultColdLeadMinutes;
  final int defaultHotLeadMinutes;

  @override
  State<CateringOrderDetailDialog> createState() =>
      _CateringOrderDetailDialogState();
}

class _CateringOrderDetailDialogState extends State<CateringOrderDetailDialog> {
  late CateringOrderDetail _detail;
  bool _isBusy = false;
  String? _errorMessage;
  DownloadedMedia? _downloadedPdf;

  @override
  void initState() {
    super.initState();
    _detail = widget.initialDetail;
  }

  Future<void> _runBusyAction(
    Future<void> Function() action, {
    required String fallbackError,
  }) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });

    try {
      await action();
      if (!mounted) return;
      setState(() => _isBusy = false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _errorMessage = fallbackError;
      });
    }
  }

  Future<void> _handlePreviewPdf() async {
    final mediaId = _detail.order.invoicePdfMediaId;
    if (mediaId == null) return;

    await _runBusyAction(
      () async {
        final downloaded = await widget.transport.downloadMedia(
          token: widget.accessToken,
          mediaId: mediaId,
        );
        if (!mounted) return;
        _downloadedPdf = downloaded;
      },
      fallbackError: 'Unable to download Invoice PDF right now.',
    );
  }

  Future<void> _handlePublishDraft() async {
    await _runBusyAction(
      () async {
        final published = await widget.transport.publishCateringOrder(
          accessToken: widget.accessToken,
          orderId: _detail.order.id,
        );
        if (!mounted) return;
        _detail = published;
      },
      fallbackError: 'Unable to publish Catering Order right now.',
    );
  }

  Future<void> _handleEditOrder() async {
    List<MenuItem> menuItems;
    try {
      menuItems = await widget.transport.listMenuItems(
        accessToken: widget.accessToken,
        includeInactive: true,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
      return;
    } on Exception {
      if (!mounted) return;
      setState(() => _errorMessage = 'Unable to load Menu Items right now.');
      return;
    }

    if (!mounted) return;

    final existingIds = _detail.lines.map((l) => l.menuItemId).toSet();
    final selectableItems = menuItems
        .where((item) => item.isActive || existingIds.contains(item.id))
        .toList(growable: false);

    final updated = await showDialog<CateringOrderDetail>(
      context: context,
      builder: (context) => CateringOrderFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        activeMenuItems: selectableItems,
        defaultColdLeadMinutes: widget.defaultColdLeadMinutes,
        defaultHotLeadMinutes: widget.defaultHotLeadMinutes,
        initialHandoffUtc: _detail.order.handoffAtUtc,
        initialOrder: _detail,
      ),
    );

    if (updated != null && mounted) {
      setState(() => _detail = updated);
    }
  }

  Future<void> _handleAddAdHocPackItem() async {
    final request = await showDialog<CreateAdHocPackItemRequest>(
      context: context,
      builder: (_) => const AddAdHocPackItemDialog(),
    );
    if (request == null || !mounted) return;

    await _runBusyAction(
      () async {
        final updated = await widget.transport.addAdHocPackItem(
          token: widget.accessToken,
          orderId: _detail.order.id,
          request: request,
        );
        if (!mounted) return;
        _detail = updated;
      },
      fallbackError: 'Unable to add ad-hoc Pack Item right now.',
    );
  }

  Future<void> _handleRemoveAdHocPackItem(String packItemId) async {
    await _runBusyAction(
      () async {
        final updated = await widget.transport.removeAdHocPackItem(
          token: widget.accessToken,
          orderId: _detail.order.id,
          packItemId: packItemId,
        );
        if (!mounted) return;
        _detail = updated;
      },
      fallbackError: 'Unable to remove ad-hoc Pack Item right now.',
    );
  }

  Future<void> _handleAcknowledgeRemoval(String packItemId) async {
    await _runBusyAction(
      () async {
        final queue = OfflineWriteQueueScope.maybeOf(context);
        if (queue != null) {
          final result = await queue.executeOrQueue<CateringOrderDetail>(
            operationType:
                OfflineMutationOperationType.acknowledgeRemovedPackItem,
            endpoint: 'POST ${cateringOrderPackItemAcknowledgeRemovalPath(
              _detail.order.id,
              packItemId,
            )}',
            payload: <String, Object?>{
              'orderId': _detail.order.id,
              'packItemId': packItemId,
            },
            summary: 'Acknowledge removed item (${_detail.order.orderNumber})',
            execute: (idempotencyKey) =>
                widget.transport.acknowledgeRemovedPackItem(
              token: widget.accessToken,
              orderId: _detail.order.id,
              packItemId: packItemId,
              idempotencyKey: idempotencyKey,
            ),
          );
          if (!mounted) return;
          if (result.isQueued) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('Saved offline — queued for sync.')),
            );
            return;
          }
          _detail = result.value!;
          return;
        }
        final updated = await widget.transport.acknowledgeRemovedPackItem(
          token: widget.accessToken,
          orderId: _detail.order.id,
          packItemId: packItemId,
        );
        if (!mounted) return;
        _detail = updated;
      },
      fallbackError: 'Unable to acknowledge removed Pack Item right now.',
    );
  }

  String _varianceTargetLabel(CateringVariance variance) {
    return variance.scope == VarianceScope.handoff
        ? 'Handoff Container Variance'
        : (variance.packItemComponentName ?? 'Pack Item');
  }

  Future<void> _handleUpdateVariance(
    CateringVariance variance,
    VarianceStatus nextStatus,
  ) async {
    final note = await showDialog<String?>(
      context: context,
      builder: (_) => _VarianceResolutionNoteDialog(
        varianceType: variance.varianceType,
        nextStatus: nextStatus,
        componentName: _varianceTargetLabel(variance),
      ),
    );
    if (note == null || !mounted) return;

    await _runBusyAction(
      () async {
        await widget.transport.updateOrderVariance(
          accessToken: widget.accessToken,
          orderId: _detail.order.id,
          varianceId: variance.id,
          request: UpdateVarianceRequest(
            status: nextStatus,
            resolutionNote: note.trim().isEmpty ? null : note.trim(),
          ),
        );
        final refreshed = await widget.transport.fetchCateringOrder(
          token: widget.accessToken,
          orderId: _detail.order.id,
        );
        if (!mounted) return;
        _detail = refreshed;
      },
      fallbackError: 'Unable to update Variance right now.',
    );
  }

  Future<void> _handleMarkPickedUp() async {
    final request = await showDialog<RecordClientPickupRequest>(
      context: context,
      builder: (_) => ClientPickupDialog(
        orderNumber: _detail.order.orderNumber,
        clientName: _detail.order.clientName,
        containerCount: _detail.order.packedContainerCount,
      ),
    );
    if (request == null || !mounted) return;

    await _runBusyAction(
      () async {
        final queue = OfflineWriteQueueScope.maybeOf(context);
        if (queue != null) {
          final result = await queue.executeOrQueue<CateringOrderDetail>(
            operationType: OfflineMutationOperationType.recordClientPickup,
            endpoint: 'POST ${cateringOrderClientPickupPath(_detail.order.id)}',
            payload: <String, Object?>{
              'orderId': _detail.order.id,
              'request': request.toJson(),
            },
            summary: 'Client Pickup ${_detail.order.orderNumber}',
            execute: (idempotencyKey) => widget.transport.recordClientPickup(
              token: widget.accessToken,
              orderId: _detail.order.id,
              request: request,
              idempotencyKey: idempotencyKey,
            ),
          );
          if (!mounted) return;
          if (result.isQueued) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(content: Text('Saved offline — queued for sync.')),
            );
            return;
          }
          _detail = result.value!;
          return;
        }
        final updated = await widget.transport.recordClientPickup(
          token: widget.accessToken,
          orderId: _detail.order.id,
          request: request,
        );
        if (!mounted) return;
        _detail = updated;
      },
      fallbackError: 'Unable to record Client Pickup Handoff right now.',
    );
  }

  Future<void> _handleCancelOrder() async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _CancelOrderReasonDialog(
        orderNumber: _detail.order.orderNumber,
      ),
    );

    if (reason == null || !mounted) return;

    await _runBusyAction(
      () async {
        final cancelled = await widget.transport.cancelCateringOrder(
          accessToken: widget.accessToken,
          orderId: _detail.order.id,
          request: CancelCateringOrderRequest(reason: reason),
        );
        if (!mounted) return;
        _detail = cancelled;
      },
      fallbackError: 'Unable to cancel Catering Order right now.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final order = _detail.order;

    return AlertDialog(
      key: const Key('catering_order_detail_dialog'),
      title: Row(
        children: <Widget>[
          Expanded(
            child: Text('${order.orderNumber} — ${order.clientName}'),
          ),
          Chip(
            key: const Key('order_detail_status_chip'),
            label: Text(order.status.displayName),
          ),
        ],
      ),
      content: SizedBox(
        width: 680,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorMessage != null) ...<Widget>[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                order.deliveryAddress == null
                    ? order.fulfillmentType.displayName
                    : '${order.fulfillmentType.displayName} • '
                        '${order.deliveryAddress}',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Handoff: ${formatOrderDateTimeInput(order.handoffAtUtc)} '
                'UTC  •  Cold Ready: '
                '${formatOrderDateTimeInput(order.coldReadyTargetAtUtc)}  •  '
                'Hot Ready: '
                '${formatOrderDateTimeInput(order.hotReadyTargetAtUtc)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (order.externalInvoiceRef != null) ...<Widget>[
                const SizedBox(height: 4),
                Text('Invoice Ref: ${order.externalInvoiceRef}'),
              ],
              if (order.dietaryTags.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: order.dietaryTags
                      .map((tag) => Chip(label: Text(tag)))
                      .toList(growable: false),
                ),
              ],
              if (order.specialInstructions != null) ...<Widget>[
                const SizedBox(height: 8),
                Text('Instructions: ${order.specialInstructions}'),
              ],
              if (order.cancellationReason != null) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  key: const Key('order_detail_cancellation_banner'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Cancelled: ${order.cancellationReason}',
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
              ],
              if (order.invoicePdfMediaId != null) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: const Key('order_detail_preview_pdf_button'),
                      onPressed: _isBusy ? null : _handlePreviewPdf,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('Preview / Download Invoice PDF'),
                    ),
                    if (order.invoicePdfDownloadUrl != null)
                      SelectableText(
                        'Download URL: ${order.invoicePdfDownloadUrl}',
                        key: const Key('order_detail_pdf_download_url'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (_downloadedPdf != null)
                      Text(
                        'Invoice PDF ready '
                        '(${_downloadedPdf!.bytes.length} bytes)',
                        key: const Key('order_detail_pdf_preview_status'),
                      ),
                  ],
                ),
              ],
              const Divider(height: 24),
              Text('Ordered Menu Items', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              for (final line in _detail.lines)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${line.quantity} × ${line.menuItemName}'),
                  subtitle: (line.dietaryTags.isNotEmpty ||
                          line.specialInstructions != null)
                      ? Text(
                          <String>[
                            if (line.dietaryTags.isNotEmpty)
                              line.dietaryTags.join(', '),
                            if (line.specialInstructions != null)
                              line.specialInstructions!,
                          ].join(' • '),
                        )
                      : null,
                ),
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    'Generated Pack List (${_detail.packItems.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (order.status == CateringOrderStatus.scheduled ||
                      order.status == CateringOrderStatus.inPrep)
                    OutlinedButton.icon(
                      key: const Key('order_detail_add_adhoc_button'),
                      onPressed: _isBusy ? null : _handleAddAdHocPackItem,
                      icon: const Icon(Icons.add),
                      label: const Text('Add Ad-Hoc Item'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (order.status == CateringOrderStatus.draft)
                const Text(
                  'Draft order — publish this Catering Order to generate its '
                  'Pack List and send it to Kitchen and Packaging.',
                )
              else if (_detail.packItems.isEmpty)
                const Text('No Pack Items generated.')
              else
                for (final item in _detail.packItems)
                  Card(
                    key: Key('detail_pack_item_${item.id}'),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  '${item.componentName} — '
                                  '${item.formattedQuantity}',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    decoration:
                                        item.status == PackItemStatus.removed
                                            ? TextDecoration.lineThrough
                                            : null,
                                  ),
                                ),
                              ),
                              if (order.status == CateringOrderStatus.inPrep &&
                                  item.isMidFlightAddition &&
                                  item.status == PackItemStatus.pending)
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Chip(
                                    key: Key('pack_item_new_${item.id}'),
                                    label: const Text('NEW'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              if (item.isAdHoc)
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Chip(
                                    key: Key('pack_item_adhoc_${item.id}'),
                                    label: const Text('Ad-Hoc'),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              if (item.status == PackItemStatus.removed)
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: Chip(
                                    key: Key('pack_item_removed_${item.id}'),
                                    label: Text(
                                      item.removedAcknowledged
                                          ? 'Removed (Acknowledged)'
                                          : 'Removed',
                                    ),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                              if (item.isAdHoc &&
                                  item.status == PackItemStatus.pending &&
                                  order.status.isOperationalActive)
                                IconButton(
                                  key: Key('pack_item_delete_adhoc_${item.id}'),
                                  tooltip: 'Remove ad-hoc item',
                                  constraints: const BoxConstraints(
                                    minWidth: 56,
                                    minHeight: 56,
                                  ),
                                  onPressed: _isBusy
                                      ? null
                                      : () =>
                                          _handleRemoveAdHocPackItem(item.id),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                          if (item.formattedDeltaBadge != null) ...<Widget>[
                            const SizedBox(height: 6),
                            Container(
                              key: Key('pack_item_delta_${item.id}'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.tertiaryContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item.formattedDeltaBadge!,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onTertiaryContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            <String>[
                              item.zone.displayName,
                              item.prepHorizon.displayName,
                              item.status.displayName,
                              if (item.dietaryTags.isNotEmpty)
                                item.dietaryTags.join(', '),
                              if (item.packNotes != null) item.packNotes!,
                            ].join(' • '),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (item.status == PackItemStatus.removed &&
                              !item.removedAcknowledged &&
                              order.status.isOperationalActive) ...<Widget>[
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              key: Key('pack_item_ack_removal_${item.id}'),
                              onPressed: _isBusy
                                  ? null
                                  : () => _handleAcknowledgeRemoval(item.id),
                              icon: const Icon(Icons.check_circle_outline),
                              label: const Text('Acknowledge Removal'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              const Divider(height: 24),
              Text(
                'Handoffs (${_detail.handoffs.length})',
                key: const Key('order_detail_handoffs_heading'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (_detail.handoffs.isEmpty)
                const Text('No Handoffs recorded on this Catering Order.')
              else
                for (final handoff in _detail.handoffs)
                  Card(
                    key: Key('detail_handoff_${handoff.id}'),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                handoff.handoffType.displayName,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Chip(
                                label: Text(
                                  '${handoff.actualContainerCount} / '
                                  '${handoff.expectedContainerCount} '
                                  'containers',
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Occurred: '
                            '${formatOrderDateTimeInput(handoff.occurredAtUtc)}'
                            ' UTC'
                            '${handoff.staffMemberName != null ? ' • By: '
                                '${handoff.staffMemberName}' : ''}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (handoff.recipientName != null &&
                              handoff.recipientName!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Recipient: ${handoff.recipientName}',
                              ),
                            ),
                          if (handoff.note != null && handoff.note!.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text('Note: ${handoff.note}'),
                            ),
                        ],
                      ),
                    ),
                  ),
              const Divider(height: 24),
              Text(
                'Variances (${_detail.variances.length})',
                key: const Key('order_detail_variances_heading'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (_detail.variances.isEmpty)
                const Text('No Variances recorded on this Catering Order.')
              else
                for (final variance in _detail.variances)
                  Card(
                    key: Key('detail_variance_${variance.id}'),
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                _varianceTargetLabel(variance),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Chip(
                                key: Key(
                                  'detail_variance_scope_${variance.id}',
                                ),
                                label: Text(variance.scope.displayName),
                                visualDensity: VisualDensity.compact,
                              ),
                              Chip(
                                label: Text(variance.varianceType.displayName),
                                backgroundColor:
                                    theme.colorScheme.errorContainer,
                                labelStyle: TextStyle(
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              Chip(
                                key: Key(
                                  'detail_variance_status_${variance.id}',
                                ),
                                label: Text(variance.status.displayName),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text('Reason: ${variance.reason}'),
                          if (variance.substitutionNote != null &&
                              variance.substitutionNote!.isNotEmpty)
                            Text(
                              'Substitution: ${variance.substitutionNote}',
                            ),
                          if (variance.staffMemberName != null)
                            Text(
                              'Logged by: ${variance.staffMemberName}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          if (variance.resolutionNote != null &&
                              variance.resolutionNote!.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(
                              'Resolution Note: ${variance.resolutionNote}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (variance.status !=
                              VarianceStatus.resolved) ...<Widget>[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                if (variance.status == VarianceStatus.open)
                                  OutlinedButton(
                                    key: Key(
                                      'variance_acknowledge_${variance.id}',
                                    ),
                                    onPressed: _isBusy
                                        ? null
                                        : () => _handleUpdateVariance(
                                              variance,
                                              VarianceStatus.acknowledged,
                                            ),
                                    child: const Text('Acknowledge'),
                                  ),
                                FilledButton(
                                  key: Key('variance_resolve_${variance.id}'),
                                  onPressed: _isBusy
                                      ? null
                                      : () => _handleUpdateVariance(
                                            variance,
                                            VarianceStatus.resolved,
                                          ),
                                  child: const Text('Resolve'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        if (order.canRecordClientPickup)
          FilledButton.icon(
            key: const Key('order_detail_mark_picked_up_button'),
            onPressed: _isBusy ? null : _handleMarkPickedUp,
            icon: const Icon(Icons.hail_outlined),
            label: const Text('Mark Picked Up'),
          ),
        if (order.status.isEditable)
          OutlinedButton.icon(
            key: const Key('order_detail_edit_button'),
            onPressed: _isBusy ? null : _handleEditOrder,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Edit Order'),
          ),
        if (order.status == CateringOrderStatus.draft)
          FilledButton(
            key: const Key('order_detail_publish_button'),
            onPressed: _isBusy ? null : _handlePublishDraft,
            child: const Text('Publish Order'),
          ),
        if (order.status.isCancellable)
          OutlinedButton(
            key: const Key('order_detail_cancel_button'),
            onPressed: _isBusy ? null : _handleCancelOrder,
            child: const Text('Cancel Order'),
          ),
        TextButton(
          key: const Key('order_detail_close_button'),
          onPressed: () => Navigator.of(context).pop(_detail),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _CancelOrderReasonDialog extends StatefulWidget {
  const _CancelOrderReasonDialog({required this.orderNumber});

  final String orderNumber;

  @override
  State<_CancelOrderReasonDialog> createState() =>
      _CancelOrderReasonDialogState();
}

class _CancelOrderReasonDialogState extends State<_CancelOrderReasonDialog> {
  final TextEditingController _reasonController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('cancel_order_reason_dialog'),
      title: Text('Cancel ${widget.orderNumber}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            'Enter a cancellation reason. Kitchen and Packaging queues will '
            'be notified immediately.',
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('cancel_order_reason_field'),
            controller: _reasonController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: 'Cancellation Reason *',
              border: const OutlineInputBorder(),
              errorText: _errorText,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Keep Order'),
        ),
        FilledButton(
          key: const Key('confirm_cancel_order_button'),
          onPressed: () {
            final trimmed = _reasonController.text.trim();
            if (trimmed.isEmpty) {
              setState(
                () => _errorText = 'Cancellation reason is required.',
              );
              return;
            }
            Navigator.of(context).pop(trimmed);
          },
          child: const Text('Confirm Cancellation'),
        ),
      ],
    );
  }
}

class _VarianceResolutionNoteDialog extends StatefulWidget {
  const _VarianceResolutionNoteDialog({
    required this.varianceType,
    required this.nextStatus,
    required this.componentName,
  });

  final VarianceType varianceType;
  final VarianceStatus nextStatus;
  final String componentName;

  @override
  State<_VarianceResolutionNoteDialog> createState() =>
      _VarianceResolutionNoteDialogState();
}

class _VarianceResolutionNoteDialogState
    extends State<_VarianceResolutionNoteDialog> {
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final actionLabel = widget.nextStatus == VarianceStatus.acknowledged
        ? 'Acknowledge'
        : 'Resolve';
    return AlertDialog(
      key: const Key('variance_resolution_dialog'),
      title: Text(
        '$actionLabel ${widget.varianceType.displayName} Variance — '
        '${widget.componentName}',
      ),
      content: SizedBox(
        width: 420,
        child: TextField(
          key: const Key('variance_resolution_note_field'),
          controller: _noteController,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Resolution Note (optional)',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('variance_resolution_confirm_button'),
          onPressed: () => Navigator.of(context).pop(_noteController.text),
          child: Text(actionLabel),
        ),
      ],
    );
  }
}
