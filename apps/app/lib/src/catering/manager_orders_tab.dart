import 'dart:async';

import 'package:kitchen_hero_app/src/catering/catering_order_detail_dialog.dart';
import 'package:kitchen_hero_app/src/catering/catering_order_form_dialog.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Orders** tab pane inside `ManagerAdminWorkspace` for browsing,
/// filtering, creating, publishing, inspecting **Pack Lists**, and cancelling
/// **Catering Orders**.
class ManagerOrdersTab extends StatefulWidget {
  const ManagerOrdersTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ManagerOrdersTab> createState() => _ManagerOrdersTabState();
}

class _ManagerOrdersTabState extends State<ManagerOrdersTab> {
  final TextEditingController _specificDateController = TextEditingController();

  CateringOrderDateWindow _selectedWindow = CateringOrderDateWindow.allUpcoming;
  String? _appliedSpecificDate;
  CateringOrderStatus? _selectedStatus;

  CateringOrderListResponse? _listResponse;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOrders());
  }

  @override
  void didUpdateWidget(covariant ManagerOrdersTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadOrders());
    }
  }

  @override
  void dispose() {
    _specificDateController.dispose();
    super.dispose();
  }

  Future<void> _loadOrders() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await widget.transport.listCateringOrders(
        token: widget.accessToken,
        window: _appliedSpecificDate == null ? _selectedWindow : null,
        date: _appliedSpecificDate,
        status: _selectedStatus,
      );
      if (!mounted) return;
      setState(() {
        _listResponse = response;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Unable to load Catering Orders right now.';
      });
    }
  }

  Future<void> _handleCreateOrder() async {
    setState(() => _errorMessage = null);

    List<MenuItem> activeMenuItems;
    try {
      activeMenuItems = await widget.transport.listMenuItems(
        accessToken: widget.accessToken,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
      return;
    } on Exception {
      if (!mounted) return;
      setState(
        () => _errorMessage = 'Unable to load active Menu Items right now.',
      );
      return;
    }

    if (!mounted) return;

    final response = _listResponse;
    final defaultDateStr = response?.bistroLocalDate ?? '2026-12-17';
    final initialHandoffUtc =
        DateTime.tryParse('${defaultDateStr}T18:00:00Z') ??
            DateTime.now().toUtc().add(const Duration(hours: 3));

    final created = await showDialog<CateringOrderDetail>(
      context: context,
      builder: (context) => CateringOrderFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        activeMenuItems: activeMenuItems,
        defaultColdLeadMinutes: response?.defaultColdLeadMinutes ?? 60,
        defaultHotLeadMinutes: response?.defaultHotLeadMinutes ?? 30,
        initialHandoffUtc: initialHandoffUtc,
      ),
    );

    if (created != null && mounted) {
      await _loadOrders();
    }
  }

  Future<void> _handleOpenOrderDetail(String orderId) async {
    setState(() => _errorMessage = null);

    CateringOrderDetail detail;
    try {
      detail = await widget.transport.fetchCateringOrder(
        token: widget.accessToken,
        orderId: orderId,
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
      return;
    } on Exception {
      if (!mounted) return;
      setState(
        () => _errorMessage = 'Unable to load Catering Order details.',
      );
      return;
    }

    if (!mounted) return;

    await showDialog<CateringOrderDetail>(
      context: context,
      builder: (context) => CateringOrderDetailDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        initialDetail: detail,
        defaultColdLeadMinutes: _listResponse?.defaultColdLeadMinutes ?? 60,
        defaultHotLeadMinutes: _listResponse?.defaultHotLeadMinutes ?? 30,
      ),
    );

    if (mounted) {
      await _loadOrders();
    }
  }

  void _selectDateWindow(CateringOrderDateWindow window) {
    setState(() {
      _selectedWindow = window;
      _appliedSpecificDate = null;
      _specificDateController.clear();
    });
    unawaited(_loadOrders());
  }

  void _applySpecificDate() {
    final trimmed = _specificDateController.text.trim();
    setState(() {
      _appliedSpecificDate = trimmed.isEmpty ? null : trimmed;
    });
    unawaited(_loadOrders());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final orders = _listResponse?.orders ?? const <CateringOrderSummary>[];

    return SingleChildScrollView(
      key: const Key('manager_orders_tab_view'),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 28,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          'Catering Orders',
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: const Key('orders_refresh_button'),
                        onPressed: _isLoading ? null : _loadOrders,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Refresh'),
                      ),
                      FilledButton.icon(
                        key: const Key('orders_new_order_button'),
                        onPressed: _handleCreateOrder,
                        icon: const Icon(Icons.add),
                        label: const Text('New Order'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  for (final window in CateringOrderDateWindow.values)
                    ChoiceChip(
                      key: Key('orders_window_${window.wireValue}'),
                      label: Text(window.displayName),
                      selected: _appliedSpecificDate == null &&
                          _selectedWindow == window,
                      onSelected: (_) => _selectDateWindow(window),
                    ),
                  SizedBox(
                    width: 165,
                    child: TextField(
                      key: const Key('orders_specific_date_field'),
                      controller: _specificDateController,
                      decoration: const InputDecoration(
                        labelText: 'Date (YYYY-MM-DD)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _applySpecificDate(),
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('orders_apply_date_button'),
                    onPressed: _applySpecificDate,
                    child: const Text('Apply Date'),
                  ),
                  SizedBox(
                    width: 200,
                    child: DropdownButtonFormField<CateringOrderStatus?>(
                      key: const Key('orders_status_filter_dropdown'),
                      initialValue: _selectedStatus,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Status',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      items: <DropdownMenuItem<CateringOrderStatus?>>[
                        const DropdownMenuItem<CateringOrderStatus?>(
                          child: Text('All Statuses'),
                        ),
                        ...CateringOrderStatus.values.map(
                          (status) => DropdownMenuItem<CateringOrderStatus?>(
                            value: status,
                            child: Text(status.displayName),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        setState(() => _selectedStatus = value);
                        unawaited(_loadOrders());
                      },
                    ),
                  ),
                ],
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  key: const Key('orders_error_banner'),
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
              ],
              const SizedBox(height: 16),
              if (_isLoading && _listResponse == null)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (orders.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No Catering Orders match the selected filters.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                for (final order in orders)
                  Card(
                    key: Key('catering_order_card_${order.id}'),
                    margin: const EdgeInsets.only(bottom: 12),
                    child: InkWell(
                      onTap: () => _handleOpenOrderDetail(order.id),
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    '${order.orderNumber} • '
                                    '${order.clientName}',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                Chip(label: Text(order.status.displayName)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _buildOrderSubtitle(order),
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                Text(
                                  '${order.lineCount} Menu Item line(s) • '
                                  '${order.packItemCount} Pack Item(s)',
                                  style: theme.textTheme.bodySmall,
                                ),
                                if (order.invoicePdfMediaId != null)
                                  const Chip(
                                    avatar: Icon(
                                      Icons.picture_as_pdf_outlined,
                                      size: 16,
                                    ),
                                    label: Text('Invoice PDF'),
                                  ),
                                if (order.openVarianceCount > 0)
                                  Chip(
                                    key: Key(
                                      'order_card_open_variances_${order.id}',
                                    ),
                                    avatar: Icon(
                                      Icons.report_problem_outlined,
                                      size: 16,
                                      color: theme.colorScheme.onErrorContainer,
                                    ),
                                    backgroundColor:
                                        theme.colorScheme.errorContainer,
                                    labelStyle: TextStyle(
                                      color: theme.colorScheme.onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    label: Text(
                                      order.openVarianceCount == 1
                                          ? '1 Open Variance'
                                          : '${order.openVarianceCount} Open '
                                              'Variances',
                                    ),
                                  ),
                                for (final tag in order.dietaryTags)
                                  Chip(label: Text(tag)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildOrderSubtitle(CateringOrderSummary order) {
    final handoffText = formatOrderDateTimeInput(order.handoffAtUtc);
    final address = order.deliveryAddress;
    if (address == null) {
      return '${order.fulfillmentType.displayName}  •  '
          'Handoff $handoffText UTC';
    }
    return '${order.fulfillmentType.displayName} • $address  •  '
        'Handoff $handoffText UTC';
  }
}
