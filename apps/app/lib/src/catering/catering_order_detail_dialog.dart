import 'package:kitchen_hero_app/src/catering/catering_order_form_dialog.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Detail dialog showing a **Catering Order**, optional Invoice PDF preview,
/// ordered **Menu Item** lines, generated **Pack List**, and `Publish` /
/// `Cancel Order` actions.
class CateringOrderDetailDialog extends StatefulWidget {
  const CateringOrderDetailDialog({
    required this.transport,
    required this.accessToken,
    required this.initialDetail,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final CateringOrderDetail initialDetail;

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
              Text(
                'Generated Pack List (${_detail.packItems.length})',
                style: theme.textTheme.titleMedium,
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
                    child: ListTile(
                      title: Text(
                        '${item.componentName} — ${item.formattedQuantity}',
                      ),
                      subtitle: Text(
                        <String>[
                          item.zone.displayName,
                          item.prepHorizon.displayName,
                          if (item.dietaryTags.isNotEmpty)
                            item.dietaryTags.join(', '),
                          if (item.packNotes != null) item.packNotes!,
                        ].join(' • '),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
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
