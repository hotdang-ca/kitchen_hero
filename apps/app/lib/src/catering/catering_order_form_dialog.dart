import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/media_upload_status_widgets.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Formats a UTC [DateTime] as `YYYY-MM-DD HH:MM` for editable form inputs.
String formatOrderDateTimeInput(DateTime dt) {
  final u = dt.toUtc();
  final y = u.year.toString().padLeft(4, '0');
  final m = u.month.toString().padLeft(2, '0');
  final d = u.day.toString().padLeft(2, '0');
  final hh = u.hour.toString().padLeft(2, '0');
  final mm = u.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $hh:$mm';
}

/// Parses `YYYY-MM-DD HH:MM` (or ISO-8601) into a UTC [DateTime].
DateTime? parseOrderDateTimeInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final normalized = trimmed.contains('T')
      ? (trimmed.endsWith('Z') ? trimmed : '${trimmed}Z')
      : '${trimmed.replaceFirst(' ', 'T')}:00Z';
  return DateTime.tryParse(normalized)?.toUtc();
}

/// Dialog for creating a new **Catering Order** (`draft` or `scheduled`) or
/// editing an existing **Catering Order** (with reopen confirmation when
/// editing a `packed` order).
class CateringOrderFormDialog extends StatefulWidget {
  const CateringOrderFormDialog({
    required this.transport,
    required this.accessToken,
    required this.activeMenuItems,
    required this.defaultColdLeadMinutes,
    required this.defaultHotLeadMinutes,
    required this.initialHandoffUtc,
    this.initialOrder,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final List<MenuItem> activeMenuItems;
  final int defaultColdLeadMinutes;
  final int defaultHotLeadMinutes;
  final DateTime initialHandoffUtc;
  final CateringOrderDetail? initialOrder;

  bool get isEditing => initialOrder != null;

  @override
  State<CateringOrderFormDialog> createState() =>
      _CateringOrderFormDialogState();
}

class _CateringOrderFormDialogState extends State<CateringOrderFormDialog> {
  final TextEditingController _clientNameController = TextEditingController();
  final TextEditingController _contactNameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _deliveryAddressController =
      TextEditingController();
  final TextEditingController _handoffController = TextEditingController();
  final TextEditingController _coldTargetController = TextEditingController();
  final TextEditingController _hotTargetController = TextEditingController();
  final TextEditingController _invoiceRefController = TextEditingController();
  final TextEditingController _dietaryTagsController = TextEditingController();
  final TextEditingController _specialInstructionsController =
      TextEditingController();

  FulfillmentType _fulfillmentType = FulfillmentType.delivery;
  bool _coldTargetManuallyEdited = false;
  bool _hotTargetManuallyEdited = false;

  String? _existingInvoicePdfMediaId;
  MediaObjectSummary? _attachedPdf;
  MediaUploadRequest? _lastFailedPdfUpload;
  bool _isUploadingPdf = false;
  double? _pdfUploadProgress;
  String? _pdfErrorMessage;
  bool _isSaving = false;
  String? _errorMessage;

  final List<_DraftOrderLine> _lines = <_DraftOrderLine>[];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialOrder;
    if (initial != null) {
      final order = initial.order;
      _clientNameController.text = order.clientName;
      _contactNameController.text = order.clientContactName ?? '';
      _phoneController.text = order.clientPhone ?? '';
      _fulfillmentType = order.fulfillmentType;
      _deliveryAddressController.text = order.deliveryAddress ?? '';
      _handoffController.text = formatOrderDateTimeInput(order.handoffAtUtc);
      _coldTargetController.text =
          formatOrderDateTimeInput(order.coldReadyTargetAtUtc);
      _hotTargetController.text =
          formatOrderDateTimeInput(order.hotReadyTargetAtUtc);
      _coldTargetManuallyEdited = true;
      _hotTargetManuallyEdited = true;
      _invoiceRefController.text = order.externalInvoiceRef ?? '';
      _existingInvoicePdfMediaId = order.invoicePdfMediaId;
      _dietaryTagsController.text = order.dietaryTags.join(', ');
      _specialInstructionsController.text = order.specialInstructions ?? '';

      for (final line in initial.lines) {
        final draft = _DraftOrderLine(menuItemId: line.menuItemId);
        draft.quantityController.text = line.quantity.toString();
        draft.dietaryTagsController.text = line.dietaryTags.join(', ');
        draft.instructionsController.text = line.specialInstructions ?? '';
        _lines.add(draft);
      }
      if (_lines.isEmpty && widget.activeMenuItems.isNotEmpty) {
        _lines.add(
          _DraftOrderLine(menuItemId: widget.activeMenuItems.first.id),
        );
      }
    } else {
      _handoffController.text =
          formatOrderDateTimeInput(widget.initialHandoffUtc);

      if (widget.activeMenuItems.isNotEmpty) {
        _lines.add(
          _DraftOrderLine(menuItemId: widget.activeMenuItems.first.id),
        );
      }
      _recomputeDefaultReadyTargets();
    }
  }

  @override
  void dispose() {
    _clientNameController.dispose();
    _contactNameController.dispose();
    _phoneController.dispose();
    _deliveryAddressController.dispose();
    _handoffController.dispose();
    _coldTargetController.dispose();
    _hotTargetController.dispose();
    _invoiceRefController.dispose();
    _dietaryTagsController.dispose();
    _specialInstructionsController.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  void _recomputeDefaultReadyTargets() {
    final handoff = parseOrderDateTimeInput(_handoffController.text);
    if (handoff == null) return;

    final menuById = <String, MenuItem>{
      for (final item in widget.activeMenuItems) item.id: item,
    };
    final lineLeads = _lines
        .map((line) => menuById[line.menuItemId])
        .whereType<MenuItem>()
        .map(
          (item) => (
            defaultColdLeadMinutes: item.defaultColdLeadMinutes,
            defaultHotLeadMinutes: item.defaultHotLeadMinutes,
          ),
        );

    final targets = computeDefaultReadyTargets(
      handoffAtUtc: handoff,
      bistroDefaultColdLeadMinutes: widget.defaultColdLeadMinutes,
      bistroDefaultHotLeadMinutes: widget.defaultHotLeadMinutes,
      lineLeadTimes: lineLeads,
    );

    if (!_coldTargetManuallyEdited) {
      _coldTargetController.text =
          formatOrderDateTimeInput(targets.coldReadyTargetAtUtc);
    }
    if (!_hotTargetManuallyEdited) {
      _hotTargetController.text =
          formatOrderDateTimeInput(targets.hotReadyTargetAtUtc);
    }
  }

  void _addLine() {
    if (widget.activeMenuItems.isEmpty) return;
    setState(() {
      _lines.add(
        _DraftOrderLine(menuItemId: widget.activeMenuItems.first.id),
      );
      _recomputeDefaultReadyTargets();
    });
  }

  void _removeLine(int index) {
    if (_lines.length <= 1) return;
    setState(() {
      _lines.removeAt(index).dispose();
      _recomputeDefaultReadyTargets();
    });
  }

  Future<void> _uploadSelectedInvoicePdf(MediaUploadRequest selected) async {
    final compressor = MediaPipelineScope.compressorOf(context);
    setState(() {
      _isUploadingPdf = true;
      _pdfUploadProgress = null;
      _pdfErrorMessage = null;
      _errorMessage = null;
    });

    try {
      final uploaded = await widget.transport.uploadMedia(
        token: widget.accessToken,
        request: selected,
        compressImage: compressor,
        onProgress: (fraction) {
          if (!mounted) return;
          setState(() => _pdfUploadProgress = fraction);
        },
      );
      if (!mounted) return;
      setState(() {
        _attachedPdf = uploaded;
        _lastFailedPdfUpload = null;
        _isUploadingPdf = false;
        _pdfUploadProgress = null;
        _pdfErrorMessage = null;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _isUploadingPdf = false;
        _pdfUploadProgress = null;
        _lastFailedPdfUpload = selected;
        _pdfErrorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to upload invoice PDF right now.',
        );
      });
    }
  }

  Future<void> _handleUploadInvoicePdf() async {
    try {
      final selected = await MediaPipelineScope.pickMedia(
        context,
        kind: MediaPickKind.pdf,
      );
      if (selected == null || !mounted) return;
      await _uploadSelectedInvoicePdf(selected);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _lastFailedPdfUpload = null;
        _pdfErrorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to select invoice PDF right now.',
        );
      });
    }
  }

  Future<void> _submit(CateringOrderStatus status) async {
    final handoff = parseOrderDateTimeInput(_handoffController.text);
    if (handoff == null) {
      setState(() {
        _errorMessage = 'Enter a valid Handoff time (YYYY-MM-DD HH:MM).';
      });
      return;
    }

    final coldTarget = parseOrderDateTimeInput(_coldTargetController.text);
    final hotTarget = parseOrderDateTimeInput(_hotTargetController.text);
    if (coldTarget == null || hotTarget == null) {
      setState(() {
        _errorMessage =
            'Enter valid Cold and Hot ready target times (YYYY-MM-DD HH:MM).';
      });
      return;
    }

    final parsedLines = <CateringOrderLineInput>[];
    for (var i = 0; i < _lines.length; i++) {
      final draft = _lines[i];
      final qty = int.tryParse(draft.quantityController.text.trim());
      if (qty == null || qty <= 0) {
        setState(() {
          _errorMessage = 'Order line #${i + 1} quantity must be a positive '
              'whole number.';
        });
        return;
      }
      parsedLines.add(
        CateringOrderLineInput(
          menuItemId: draft.menuItemId,
          quantity: qty,
          dietaryTags: _splitTags(draft.dietaryTagsController.text),
          specialInstructions: _trimOrNull(draft.instructionsController.text),
        ),
      );
    }

    final request = CreateCateringOrderRequest(
      clientName: _clientNameController.text.trim(),
      clientContactName: _trimOrNull(_contactNameController.text),
      clientPhone: _trimOrNull(_phoneController.text),
      fulfillmentType: _fulfillmentType,
      deliveryAddress: _fulfillmentType == FulfillmentType.delivery
          ? _deliveryAddressController.text.trim()
          : null,
      handoffAtUtc: handoff,
      coldReadyTargetAtUtc: _coldTargetManuallyEdited ? coldTarget : null,
      hotReadyTargetAtUtc: _hotTargetManuallyEdited ? hotTarget : null,
      externalInvoiceRef: _trimOrNull(_invoiceRefController.text),
      invoicePdfMediaId: _attachedPdf?.id,
      dietaryTags: _splitTags(_dietaryTagsController.text),
      specialInstructions: _trimOrNull(_specialInstructionsController.text),
      status: status,
      lines: parsedLines,
    );

    final validationError = validateCreateCateringOrderRequest(request);
    if (validationError != null) {
      setState(() => _errorMessage = validationError.message);
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final created = await widget.transport.createCateringOrder(
        accessToken: widget.accessToken,
        request: request,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Unable to save Catering Order right now.';
      });
    }
  }

  Future<void> _submitEdit() async {
    final initial = widget.initialOrder!;
    final handoff = parseOrderDateTimeInput(_handoffController.text);
    if (handoff == null) {
      setState(() {
        _errorMessage = 'Enter a valid Handoff time (YYYY-MM-DD HH:MM).';
      });
      return;
    }

    final coldTarget = parseOrderDateTimeInput(_coldTargetController.text);
    final hotTarget = parseOrderDateTimeInput(_hotTargetController.text);
    if (coldTarget == null || hotTarget == null) {
      setState(() {
        _errorMessage =
            'Enter valid Cold and Hot ready target times (YYYY-MM-DD HH:MM).';
      });
      return;
    }

    final parsedLines = <CateringOrderLineInput>[];
    for (var i = 0; i < _lines.length; i++) {
      final draft = _lines[i];
      final qty = int.tryParse(draft.quantityController.text.trim());
      if (qty == null || qty <= 0) {
        setState(() {
          _errorMessage = 'Order line #${i + 1} quantity must be a positive '
              'whole number.';
        });
        return;
      }
      parsedLines.add(
        CateringOrderLineInput(
          menuItemId: draft.menuItemId,
          quantity: qty,
          dietaryTags: _splitTags(draft.dietaryTagsController.text),
          specialInstructions: _trimOrNull(draft.instructionsController.text),
        ),
      );
    }

    var confirmReopenPacked = false;
    if (initial.order.status == CateringOrderStatus.packed) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const Key('reopen_packed_order_dialog'),
          title: Text('Reopen Packed Order ${initial.order.orderNumber}?'),
          content: const Text(
            'This Catering Order is already marked Packed. Saving edits will '
            'reopen it to In Prep, diff its Pack List, and alert Packaging '
            'immediately.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep Packed'),
            ),
            FilledButton(
              key: const Key('confirm_reopen_packed_button'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Reopen & Save Changes'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      confirmReopenPacked = true;
    }

    final request = UpdateCateringOrderRequest(
      clientName: _clientNameController.text.trim(),
      clientContactName: _trimOrNull(_contactNameController.text),
      clientPhone: _trimOrNull(_phoneController.text),
      fulfillmentType: _fulfillmentType,
      deliveryAddress: _fulfillmentType == FulfillmentType.delivery
          ? _deliveryAddressController.text.trim()
          : null,
      handoffAtUtc: handoff,
      coldReadyTargetAtUtc: coldTarget,
      hotReadyTargetAtUtc: hotTarget,
      externalInvoiceRef: _trimOrNull(_invoiceRefController.text),
      invoicePdfMediaId: _attachedPdf?.id ?? _existingInvoicePdfMediaId,
      dietaryTags: _splitTags(_dietaryTagsController.text),
      specialInstructions: _trimOrNull(_specialInstructionsController.text),
      confirmReopenPacked: confirmReopenPacked,
      lines: parsedLines,
    );

    final validationError = validateUpdateCateringOrderRequest(request);
    if (validationError != null) {
      setState(() => _errorMessage = validationError.message);
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final updated = await widget.transport.updateCateringOrder(
        accessToken: widget.accessToken,
        orderId: initial.order.id,
        request: request,
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Unable to update Catering Order right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('catering_order_form_dialog'),
      title: Text(
        widget.isEditing
            ? 'Edit ${widget.initialOrder!.order.orderNumber}'
            : 'New Catering Order',
      ),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorMessage != null) ...<Widget>[
                Container(
                  key: const Key('catering_order_form_error'),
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
              TextField(
                key: const Key('order_client_name_field'),
                controller: _clientNameController,
                decoration: const InputDecoration(
                  labelText: 'Client Name *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('order_contact_name_field'),
                      controller: _contactNameController,
                      decoration: const InputDecoration(
                        labelText: 'Contact Name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('order_phone_field'),
                      controller: _phoneController,
                      decoration: const InputDecoration(
                        labelText: 'Phone',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<FulfillmentType>(
                key: const Key('order_fulfillment_type_dropdown'),
                initialValue: _fulfillmentType,
                decoration: const InputDecoration(
                  labelText: 'Fulfillment Type',
                  border: OutlineInputBorder(),
                ),
                items: FulfillmentType.values
                    .map(
                      (type) => DropdownMenuItem<FulfillmentType>(
                        value: type,
                        child: Text(type.displayName),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _fulfillmentType = value);
                  }
                },
              ),
              if (_fulfillmentType == FulfillmentType.delivery) ...<Widget>[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('order_delivery_address_field'),
                  controller: _deliveryAddressController,
                  decoration: const InputDecoration(
                    labelText: 'Delivery Address *',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('order_handoff_at_field'),
                controller: _handoffController,
                onChanged: (_) => _recomputeDefaultReadyTargets(),
                decoration: const InputDecoration(
                  labelText: 'Handoff Time (YYYY-MM-DD HH:MM UTC) *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('order_cold_ready_target_field'),
                      controller: _coldTargetController,
                      onChanged: (_) => _coldTargetManuallyEdited = true,
                      decoration: const InputDecoration(
                        labelText: 'Cold Ready Target (UTC)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('order_hot_ready_target_field'),
                      controller: _hotTargetController,
                      onChanged: (_) => _hotTargetManuallyEdited = true,
                      decoration: const InputDecoration(
                        labelText: 'Hot Ready Target (UTC)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('order_external_invoice_ref_field'),
                controller: _invoiceRefController,
                decoration: const InputDecoration(
                  labelText: 'External Invoice Reference',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const Key('order_upload_invoice_pdf_button'),
                    onPressed: _isUploadingPdf ? null : _handleUploadInvoicePdf,
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: Text(
                      _isUploadingPdf
                          ? 'Uploading PDF...'
                          : (_attachedPdf == null
                              ? 'Attach Invoice PDF'
                              : 'Replace Invoice PDF'),
                    ),
                  ),
                  if (_attachedPdf != null)
                    Chip(
                      key: const Key('order_attached_pdf_chip'),
                      label: Text(
                        'Invoice PDF attached '
                        '(${_attachedPdf!.byteSize} bytes • '
                        '${_attachedPdf!.downloadUrl})',
                      ),
                      onDeleted: () => setState(() => _attachedPdf = null),
                    ),
                ],
              ),
              if (_isUploadingPdf) ...<Widget>[
                const SizedBox(height: 8),
                MediaUploadProgressBar(
                  progress: _pdfUploadProgress,
                  label: 'Uploading PDF',
                  progressBarKey: const Key('order_invoice_pdf_progress_bar'),
                  statusTextKey: const Key('order_invoice_pdf_progress_text'),
                ),
              ],
              if (_pdfErrorMessage != null) ...<Widget>[
                const SizedBox(height: 8),
                MediaUploadErrorBanner(
                  bannerKey: const Key('order_invoice_pdf_error'),
                  retryButtonKey: const Key('order_invoice_pdf_retry_button'),
                  message: _pdfErrorMessage!,
                  onRetry: _isUploadingPdf || _lastFailedPdfUpload == null
                      ? null
                      : () => _uploadSelectedInvoicePdf(_lastFailedPdfUpload!),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('order_dietary_tags_field'),
                controller: _dietaryTagsController,
                decoration: const InputDecoration(
                  labelText: 'Order Dietary / Allergen Tags (comma-separated)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('order_special_instructions_field'),
                controller: _specialInstructionsController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Special Instructions',
                  border: OutlineInputBorder(),
                ),
              ),
              const Divider(height: 28),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Menu Item Lines',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('order_add_line_button'),
                    onPressed: widget.activeMenuItems.isEmpty ? null : _addLine,
                    icon: const Icon(Icons.add),
                    label: const Text('Add Line'),
                  ),
                ],
              ),
              if (widget.activeMenuItems.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No active Menu Items exist in the Catalog yet.',
                  ),
                )
              else
                for (var i = 0; i < _lines.length; i++) ...<Widget>[
                  const SizedBox(height: 8),
                  Card(
                    key: Key('order_line_card_$i'),
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                flex: 3,
                                child: DropdownButtonFormField<String>(
                                  key: Key('order_line_menu_item_$i'),
                                  initialValue: _lines[i].menuItemId,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Menu Item',
                                    border: OutlineInputBorder(),
                                  ),
                                  items: widget.activeMenuItems
                                      .map(
                                        (item) => DropdownMenuItem<String>(
                                          value: item.id,
                                          child: Text(item.name),
                                        ),
                                      )
                                      .toList(growable: false),
                                  onChanged: (value) {
                                    if (value != null) {
                                      setState(() {
                                        _lines[i].menuItemId = value;
                                        _recomputeDefaultReadyTargets();
                                      });
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  key: Key('order_line_quantity_$i'),
                                  controller: _lines[i].quantityController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Qty',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              if (_lines.length > 1)
                                IconButton(
                                  key: Key('order_remove_line_$i'),
                                  tooltip: 'Remove line',
                                  constraints: const BoxConstraints(
                                    minWidth: 56,
                                    minHeight: 56,
                                  ),
                                  onPressed: () => _removeLine(i),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: TextField(
                                  key: Key('order_line_dietary_$i'),
                                  controller: _lines[i].dietaryTagsController,
                                  decoration: const InputDecoration(
                                    labelText: 'Line Dietary Tags',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  key: Key('order_line_instructions_$i'),
                                  controller: _lines[i].instructionsController,
                                  decoration: const InputDecoration(
                                    labelText: 'Line Special Instructions',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (widget.isEditing)
          FilledButton(
            key: const Key('order_save_changes_button'),
            onPressed: _isSaving || widget.activeMenuItems.isEmpty
                ? null
                : _submitEdit,
            child: const Text('Save Changes'),
          )
        else ...<Widget>[
          OutlinedButton(
            key: const Key('order_save_draft_button'),
            onPressed: _isSaving || widget.activeMenuItems.isEmpty
                ? null
                : () => _submit(CateringOrderStatus.draft),
            child: const Text('Save as Draft'),
          ),
          FilledButton(
            key: const Key('order_publish_button'),
            onPressed: _isSaving || widget.activeMenuItems.isEmpty
                ? null
                : () => _submit(CateringOrderStatus.scheduled),
            child: const Text('Publish Order'),
          ),
        ],
      ],
    );
  }
}

class _DraftOrderLine {
  _DraftOrderLine({required this.menuItemId});

  String menuItemId;
  final TextEditingController quantityController =
      TextEditingController(text: '10');
  final TextEditingController dietaryTagsController = TextEditingController();
  final TextEditingController instructionsController = TextEditingController();

  void dispose() {
    quantityController.dispose();
    dietaryTagsController.dispose();
    instructionsController.dispose();
  }
}

List<String> _splitTags(String raw) {
  return raw
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
}

String? _trimOrNull(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}
