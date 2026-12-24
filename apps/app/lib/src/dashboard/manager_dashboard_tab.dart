import 'dart:async';

import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated live **Dashboard** sub-tab inside `ManagerAdminWorkspace`.
///
/// Serves as the default landing tab for **Managers** and **Admins**, loads the
/// aggregated `GET /api/v1/operations/dashboard` snapshot, subscribes to all
/// five WebSocket topics (`checklists`, `orders`, `packaging`, `trips`,
/// `alerts`) for automatic live refresh, supports inline **Acknowledge** and
/// **Resolve** workflows for **Variances** and **Condition Reports**, and
/// provides quick-jump links to sibling workspace tabs.
class ManagerDashboardTab extends StatefulWidget {
  const ManagerDashboardTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    required this.onSelectTab,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;
  final ValueChanged<ManagerAdminTab> onSelectTab;

  @override
  State<ManagerDashboardTab> createState() => _ManagerDashboardTabState();
}

class _ManagerDashboardTabState extends State<ManagerDashboardTab> {
  OperationsDashboardSnapshot? _snapshot;
  bool _isLoading = false;
  String? _errorMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDashboard());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = RealtimeConnectionScope.maybeOf(context);
    if (!identical(controller, _realtimeController)) {
      unawaited(_realtimeSubscription?.cancel());
      _realtimeSubscription = null;
      _realtimeController = controller;
      if (controller != null) {
        controller.subscribe(EventTopic.values);
        _realtimeSubscription = controller.events.listen((_) {
          if (mounted) {
            unawaited(_loadDashboard(showSpinner: false));
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ManagerDashboardTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadDashboard());
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    super.dispose();
  }

  Future<void> _loadDashboard({bool showSpinner = true}) async {
    if (showSpinner && mounted) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      final snapshot = await widget.transport.fetchOperationsDashboard(
        accessToken: widget.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _snapshot = snapshot;
        _isLoading = false;
        _errorMessage = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = error.error.message;
      });
    }
  }

  Future<void> _handleVarianceAction(
    DashboardVarianceAttentionItem item,
    VarianceStatus nextStatus,
  ) async {
    final note = await showDialog<String?>(
      context: context,
      builder: (_) => _DashboardVarianceActionDialog(
        item: item,
        nextStatus: nextStatus,
      ),
    );
    if (note == null || !mounted) return;

    try {
      await widget.transport.updateOrderVariance(
        accessToken: widget.accessToken,
        orderId: item.cateringOrderId,
        varianceId: item.variance.id,
        request: UpdateVarianceRequest(
          status: nextStatus,
          resolutionNote: note.trim().isEmpty ? null : note.trim(),
        ),
      );
      if (!mounted) return;
      await _loadDashboard(showSpinner: false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _acknowledgeConditionReport(
    DashboardConditionReportAttentionItem item,
  ) async {
    try {
      await widget.transport.updateConditionReport(
        accessToken: widget.accessToken,
        reportId: item.conditionReport.id,
        request: const UpdateConditionReportRequest(
          status: ConditionReportStatus.acknowledged,
        ),
      );
      if (!mounted) return;
      await _loadDashboard(showSpinner: false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openResolveConditionReportDialog(
    DashboardConditionReportAttentionItem item,
  ) async {
    final resolved = await showDialog<ConditionReport>(
      context: context,
      builder: (_) => _DashboardResolveConditionReportDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        item: item,
      ),
    );
    if (resolved != null && mounted) {
      await _loadDashboard(showSpinner: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _snapshot;

    return RefreshIndicator(
      onRefresh: () => _loadDashboard(showSpinner: false),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildHeader(theme, snapshot),
            const SizedBox(height: 16),
            if (_errorMessage != null) ...<Widget>[
              _buildErrorBanner(theme, _errorMessage!),
              const SizedBox(height: 16),
            ],
            if (_isLoading && snapshot == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (snapshot != null) ...<Widget>[
              _buildAttentionSection(theme, snapshot),
              const SizedBox(height: 16),
              _buildChecklistsSection(theme, snapshot),
              const SizedBox(height: 16),
              _buildCateringPipelineSection(theme, snapshot),
              const SizedBox(height: 16),
              _buildFleetSection(theme, snapshot),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    OperationsDashboardSnapshot? snapshot,
  ) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Operations Dashboard',
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(
              snapshot == null
                  ? "Live overview of today's Checklist Runs, Catering Orders, "
                      'Vehicles, Trips, Variances, and Condition Reports.'
                  : 'Today: ${snapshot.todayDate} (${snapshot.bistroTimezone})',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton.icon(
              key: const Key('dashboard_jump_history'),
              onPressed: () => widget.onSelectTab(ManagerAdminTab.history),
              icon: const Icon(Icons.history_outlined),
              label: const Text('Open History'),
            ),
            FilledButton.tonalIcon(
              key: const Key('dashboard_refresh_button'),
              onPressed:
                  _isLoading ? null : () => _loadDashboard(showSpinner: false),
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildErrorBanner(ThemeData theme, String message) {
    return Container(
      key: const Key('dashboard_error_banner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          const SizedBox(width: 12),
          TextButton(
            key: const Key('dashboard_retry_button'),
            onPressed: _loadDashboard,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildAttentionSection(
    ThemeData theme,
    OperationsDashboardSnapshot snapshot,
  ) {
    final items = snapshot.attentionQueue;
    return Card(
      key: const Key('dashboard_section_attention'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.warning_amber_rounded,
                  color: items.isEmpty
                      ? theme.colorScheme.primary
                      : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Attention Queue (${items.length})',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Open & acknowledged Variances and Condition Reports',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            if (items.isEmpty)
              Text(
                'All clear — no open Variances or Condition Reports.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Column(
                children: items
                    .map((item) => _buildAttentionCard(theme, item))
                    .toList(growable: false),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttentionCard(ThemeData theme, DashboardAttentionItem item) {
    return switch (item) {
      DashboardVarianceAttentionItem() => _buildVarianceAttentionCard(
          theme,
          item,
        ),
      DashboardConditionReportAttentionItem() =>
        _buildConditionReportAttentionCard(theme, item),
    };
  }

  Widget _buildVarianceAttentionCard(
    ThemeData theme,
    DashboardVarianceAttentionItem item,
  ) {
    final variance = item.variance;
    final targetLabel =
        variance.packItemComponentName ?? 'Handoff Container Count';
    return Card(
      key: Key('dashboard_attention_variance_${variance.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Chip(
                  label: Text(
                    'Variance • ${variance.varianceType.displayName}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(variance.status.displayName),
                  visualDensity: VisualDensity.compact,
                ),
                Text(
                  '${item.orderNumber} — ${item.clientName}',
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '$targetLabel: ${variance.reason}',
              style: theme.textTheme.bodyMedium,
            ),
            if (variance.substitutionNote != null &&
                variance.substitutionNote!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Substitution: ${variance.substitutionNote}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (variance.status == VarianceStatus.open)
                  OutlinedButton(
                    key: Key('dashboard_acknowledge_variance_${variance.id}'),
                    onPressed: () => _handleVarianceAction(
                      item,
                      VarianceStatus.acknowledged,
                    ),
                    child: const Text('Acknowledge'),
                  ),
                FilledButton(
                  key: Key('dashboard_resolve_variance_${variance.id}'),
                  onPressed: () => _handleVarianceAction(
                    item,
                    VarianceStatus.resolved,
                  ),
                  child: const Text('Resolve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConditionReportAttentionCard(
    ThemeData theme,
    DashboardConditionReportAttentionItem item,
  ) {
    final report = item.conditionReport;
    final isUnsafe = report.severity == ConditionReportSeverity.unsafeDoNotUse;
    return Card(
      key: Key('dashboard_attention_report_${report.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      color: isUnsafe
          ? theme.colorScheme.errorContainer.withValues(alpha: 0.35)
          : theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Chip(
                  label: Text(
                    'Condition Report • ${report.severity.displayName}',
                  ),
                  backgroundColor:
                      isUnsafe ? theme.colorScheme.errorContainer : null,
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(report.status.displayName),
                  visualDensity: VisualDensity.compact,
                ),
                Text(
                  report.assetLabel ?? report.assetId,
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(report.description, style: theme.textTheme.bodyMedium),
            if (report.reportedByStaffName != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Reported by ${report.reportedByStaffName} '
                '(${report.checkPhase.displayName})',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (report.status == ConditionReportStatus.open)
                  OutlinedButton(
                    key: Key('dashboard_acknowledge_report_${report.id}'),
                    onPressed: () => _acknowledgeConditionReport(item),
                    child: const Text('Acknowledge'),
                  ),
                FilledButton(
                  key: Key('dashboard_resolve_report_${report.id}'),
                  onPressed: () => _openResolveConditionReportDialog(item),
                  child: const Text('Resolve'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChecklistsSection(
    ThemeData theme,
    OperationsDashboardSnapshot snapshot,
  ) {
    final section = snapshot.checklists;
    return Card(
      key: const Key('dashboard_section_checklists'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('Checklist Runs', style: theme.textTheme.titleMedium),
                OutlinedButton.icon(
                  key: const Key('dashboard_jump_checklists'),
                  onPressed: () =>
                      widget.onSelectTab(ManagerAdminTab.checklists),
                  icon: const Icon(Icons.fact_check_outlined),
                  label: const Text('Open Checklists'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _MetricChip(
                  label: 'Overdue: ${section.overdueCount}',
                  highlightError: section.overdueCount > 0,
                ),
                _MetricChip(label: 'Open: ${section.openCount}'),
                _MetricChip(label: 'Completed: ${section.completedCount}'),
                _MetricChip(
                  label: 'Completed Late: ${section.completedLateCount}',
                ),
                if (section.carryoverOverdueCount > 0)
                  _MetricChip(
                    label: '${section.carryoverOverdueCount} Carryover Overdue',
                    highlightError: true,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (section.runs.isEmpty)
              Text(
                'No Checklist Runs scheduled for today.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Column(
                children: section.runs.map((run) {
                  final isCarryover =
                      run.status == ChecklistRunStatus.overdue &&
                          run.scheduledDate.compareTo(snapshot.todayDate) < 0;
                  final carryoverNote =
                      isCarryover ? ' • Carryover (${run.scheduledDate})' : '';
                  final outOfRangeNote = run.outOfRangeItemsCount > 0
                      ? ' • ${run.outOfRangeItemsCount} out of range'
                      : '';
                  return ListTile(
                    key: Key('dashboard_checklist_run_${run.id}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(run.title),
                    subtitle: Text(
                      '${run.status.displayName} • '
                      '${run.resolvedRequiredItemsCount}/'
                      '${run.requiredItemsCount} required items'
                      '$carryoverNote$outOfRangeNote',
                    ),
                    trailing: Chip(
                      label: Text(run.status.displayName),
                      backgroundColor: run.status == ChecklistRunStatus.overdue
                          ? theme.colorScheme.errorContainer
                          : null,
                      visualDensity: VisualDensity.compact,
                    ),
                  );
                }).toList(growable: false),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCateringPipelineSection(
    ThemeData theme,
    OperationsDashboardSnapshot snapshot,
  ) {
    final pipeline = snapshot.cateringPipeline;
    return Card(
      key: const Key('dashboard_section_orders'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  "Today's Catering Order Pipeline",
                  style: theme.textTheme.titleMedium,
                ),
                OutlinedButton.icon(
                  key: const Key('dashboard_jump_orders'),
                  onPressed: () => widget.onSelectTab(ManagerAdminTab.orders),
                  icon: const Icon(Icons.restaurant_menu_outlined),
                  label: const Text('Open Orders'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                _PipelineBucketCard(
                  label: 'Prepping',
                  count: pipeline.preppingCount,
                  subtitle: 'Scheduled & In Prep',
                ),
                _PipelineBucketCard(
                  label: 'Packed',
                  count: pipeline.packedCount,
                  subtitle: 'Ready for Handoff',
                ),
                _PipelineBucketCard(
                  label: 'Loaded',
                  count: pipeline.loadedCount,
                  subtitle: 'Out for Delivery',
                ),
                _PipelineBucketCard(
                  label: 'Completed',
                  count: pipeline.completedCount,
                  subtitle: 'Delivered & Picked Up',
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                Chip(
                  key: const Key('dashboard_tomorrow_advance_prep_chip'),
                  avatar: const Icon(Icons.event_note_outlined, size: 18),
                  label: Text(
                    'Tomorrow Advance Prep: '
                    '${pipeline.tomorrowAdvancePrepCount}',
                  ),
                ),
                Chip(
                  key: const Key('dashboard_cancelled_orders_chip'),
                  label: Text('Cancelled Today: ${pipeline.cancelledCount}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFleetSection(
    ThemeData theme,
    OperationsDashboardSnapshot snapshot,
  ) {
    final fleet = snapshot.fleet;
    return Card(
      key: const Key('dashboard_section_fleet'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  'Vehicles & Live Trips (${fleet.length})',
                  style: theme.textTheme.titleMedium,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: const Key('dashboard_jump_trips'),
                      onPressed: () =>
                          widget.onSelectTab(ManagerAdminTab.trips),
                      icon: const Icon(Icons.local_shipping_outlined),
                      label: const Text('Open Trips'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('dashboard_jump_fleet'),
                      onPressed: () =>
                          widget.onSelectTab(ManagerAdminTab.fleet),
                      icon: const Icon(Icons.directions_car_outlined),
                      label: const Text('Open Fleet'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (fleet.isEmpty)
              Text(
                'No active Vehicles configured.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            else
              Column(
                children: fleet.map((vehicle) {
                  final trip = vehicle.activeTrip;
                  return Card(
                    key: Key('dashboard_vehicle_${vehicle.vehicleId}'),
                    margin: const EdgeInsets.only(bottom: 8),
                    color: theme.colorScheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                vehicle.name,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                '(${vehicle.licensePlate})',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              Chip(
                                label: Text(vehicle.status.displayName),
                                backgroundColor:
                                    vehicle.status == VehicleStatus.outOfService
                                        ? theme.colorScheme.errorContainer
                                        : null,
                                visualDensity: VisualDensity.compact,
                              ),
                              Text(
                                '${vehicle.currentOdometer} km',
                                style: theme.textTheme.bodyMedium,
                              ),
                            ],
                          ),
                          if (trip != null) ...<Widget>[
                            const SizedBox(height: 6),
                            Text(
                              () {
                                final stopsText = trip.totalStopCount > 0
                                    ? ' • ${trip.completedStopCount}/'
                                        '${trip.totalStopCount} stops'
                                    : '';
                                return 'Driver: ${trip.driverName} • '
                                    '${trip.purpose.displayName} '
                                    '(${trip.stage.displayName})$stopsText';
                              }(),
                              style: theme.textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Last check-in: '
                              '${_formatUtcTimestamp(trip.lastCheckInAtUtc)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }).toList(growable: false),
              ),
          ],
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.label,
    this.highlightError = false,
  });

  final String label;
  final bool highlightError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Chip(
      label: Text(label),
      backgroundColor: highlightError ? theme.colorScheme.errorContainer : null,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _PipelineBucketCard extends StatelessWidget {
  const _PipelineBucketCard({
    required this.label,
    required this.count,
    required this.subtitle,
  });

  final String label;
  final int count;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 160,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Text('$count', style: theme.textTheme.headlineMedium),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardVarianceActionDialog extends StatefulWidget {
  const _DashboardVarianceActionDialog({
    required this.item,
    required this.nextStatus,
  });

  final DashboardVarianceAttentionItem item;
  final VarianceStatus nextStatus;

  @override
  State<_DashboardVarianceActionDialog> createState() =>
      _DashboardVarianceActionDialogState();
}

class _DashboardVarianceActionDialogState
    extends State<_DashboardVarianceActionDialog> {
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
    final targetLabel =
        widget.item.variance.packItemComponentName ?? 'Handoff Container Count';

    return AlertDialog(
      key: const Key('dashboard_variance_action_dialog'),
      title: Text(
        '$actionLabel ${widget.item.variance.varianceType.displayName} '
        'Variance',
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              '${widget.item.orderNumber} (${widget.item.clientName}) — '
              '$targetLabel',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('dashboard_variance_note_field'),
              controller: _noteController,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Resolution Note (optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('dashboard_variance_confirm_button'),
          onPressed: () => Navigator.of(context).pop(_noteController.text),
          child: Text(actionLabel),
        ),
      ],
    );
  }
}

class _DashboardResolveConditionReportDialog extends StatefulWidget {
  const _DashboardResolveConditionReportDialog({
    required this.transport,
    required this.accessToken,
    required this.item,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final DashboardConditionReportAttentionItem item;

  @override
  State<_DashboardResolveConditionReportDialog> createState() =>
      _DashboardResolveConditionReportDialogState();
}

class _DashboardResolveConditionReportDialogState
    extends State<_DashboardResolveConditionReportDialog> {
  final TextEditingController _noteController = TextEditingController();
  late bool _returnVehicleToParked;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _returnVehicleToParked = widget.item.offerReturnVehicleToParked;
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final note = _noteController.text.trim();
    if (note.isEmpty) {
      setState(() => _errorMessage = 'A resolution note is required.');
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final updated = await widget.transport.updateConditionReport(
        accessToken: widget.accessToken,
        reportId: widget.item.conditionReport.id,
        request: UpdateConditionReportRequest(
          status: ConditionReportStatus.resolved,
          resolutionNote: note,
          returnVehicleToParked: _returnVehicleToParked,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = error.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      key: const Key('dashboard_resolve_report_dialog'),
      title: const Text('Resolve Condition Report'),
      content: SizedBox(
        width: 440,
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
              widget.item.conditionReport.description,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('dashboard_report_resolution_note_field'),
              controller: _noteController,
              maxLines: 3,
              enabled: !_isSaving,
              decoration: const InputDecoration(
                labelText: 'Resolution Note',
                hintText: 'Describe the repair or inspection completed',
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.item.offerReturnVehicleToParked) ...<Widget>[
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const Key('dashboard_report_return_to_parked_checkbox'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Return vehicle to Parked'),
                subtitle: const Text(
                  'This is the final open Unsafe — Do Not Use report for this '
                  'Vehicle.',
                ),
                value: _returnVehicleToParked,
                onChanged: _isSaving
                    ? null
                    : (value) =>
                        setState(() => _returnVehicleToParked = value ?? false),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('dashboard_report_resolve_confirm_button'),
          onPressed: _isSaving ? null : _confirm,
          child: Text(_isSaving ? 'Resolving...' : 'Confirm Resolution'),
        ),
      ],
    );
  }
}

String _formatUtcTimestamp(DateTime utc) {
  final dt = utc.toUtc();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$y-$m-$d $h:$min UTC';
}
