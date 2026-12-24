import 'dart:async';

import 'package:kitchen_hero_app/src/history/csv_file_saver.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

enum _HistorySubView {
  checklists(label: 'Checklists'),
  trips(label: 'Trips & Mileage'),
  fulfillment(label: 'Fulfillment & Variances');

  const _HistorySubView({required this.label});

  final String label;
}

/// Isolated **History** sub-tab inside `ManagerAdminWorkspace`.
///
/// Hosts filterable, 50-row paginated historical tables and one-click
/// server-generated RFC 4180 CSV exports for **Checklists**, **Trips &
/// Mileage**, and **Fulfillment & Variances**.
class ManagerHistoryTab extends StatefulWidget {
  const ManagerHistoryTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ManagerHistoryTab> createState() => _ManagerHistoryTabState();
}

class _ManagerHistoryTabState extends State<ManagerHistoryTab> {
  _HistorySubView _subView = _HistorySubView.checklists;

  final TextEditingController _fromController = TextEditingController();
  final TextEditingController _toController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();

  // Reference options for domain dropdown filters.
  List<ChecklistTemplate> _templates = const <ChecklistTemplate>[];
  List<Vehicle> _vehicles = const <Vehicle>[];
  final Map<String, String> _driversById = <String, String>{};

  // Checklists filters.
  String? _selectedTemplateId;
  ChecklistRunStatus? _selectedChecklistStatus;

  // Trips & Mileage filters.
  String? _selectedVehicleId;
  String? _selectedDriverId;
  TripPurpose? _selectedTripPurpose;
  TripStage? _selectedTripStage;

  // Fulfillment & Variances filters.
  CateringOrderStatus? _selectedOrderStatus;
  bool _hasVariancesOnly = false;

  // Pagination & loaded data.
  int _page = 1;
  bool _isLoading = true;
  bool _isExporting = false;
  String? _errorMessage;
  String? _exportMessage;

  PaginatedHistoryResponse<ChecklistHistoryRow>? _checklistPage;
  PaginatedHistoryResponse<TripHistoryRow>? _tripPage;
  PaginatedHistoryResponse<FulfillmentHistoryRow>? _fulfillmentPage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadReferenceFilters());
    unawaited(_loadCurrentSubView());
  }

  @override
  void dispose() {
    _fromController.dispose();
    _toController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadReferenceFilters() async {
    try {
      final results = await Future.wait<Object?>(<Future<Object?>>[
        widget.transport.listChecklistTemplates(
          token: widget.accessToken,
          includeInactive: true,
        ),
        widget.transport.listVehicles(
          accessToken: widget.accessToken,
          includeInactive: true,
        ),
        _tryFetchDrivers(),
      ]);
      if (!mounted) return;
      final fetchedDrivers = results[2]! as List<StaffMemberSummary>;
      setState(() {
        _templates = results[0]! as List<ChecklistTemplate>;
        _vehicles = results[1]! as List<Vehicle>;
        for (final driver in fetchedDrivers) {
          _driversById[driver.id] = driver.displayName;
        }
      });
    } on Exception {
      // Non-fatal: history tables remain usable even if reference dropdowns
      // cannot be populated.
    }
  }

  Future<List<StaffMemberSummary>> _tryFetchDrivers() async {
    if (!widget.staffMember.hasRole(StaffRole.admin)) {
      return const <StaffMemberSummary>[];
    }
    try {
      final staff = await widget.transport.listStaffMembers(
        accessToken: widget.accessToken,
      );
      return staff
          .where((member) => member.roles.contains(StaffRole.driver))
          .toList(growable: false);
    } on Exception {
      return const <StaffMemberSummary>[];
    }
  }

  Future<void> _loadCurrentSubView() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      switch (_subView) {
        case _HistorySubView.checklists:
          final result = await widget.transport.fetchChecklistHistory(
            accessToken: widget.accessToken,
            filter: _currentChecklistFilter(),
          );
          if (!mounted) return;
          setState(() {
            _checklistPage = result;
            _syncDefaultDatesIfBlank(result.fromDate, result.toDate);
            _isLoading = false;
          });
        case _HistorySubView.trips:
          final result = await widget.transport.fetchTripHistory(
            accessToken: widget.accessToken,
            filter: _currentTripFilter(),
          );
          if (!mounted) return;
          setState(() {
            _tripPage = result;
            for (final row in result.items) {
              _driversById.putIfAbsent(row.driverStaffId, () => row.driverName);
            }
            _syncDefaultDatesIfBlank(result.fromDate, result.toDate);
            _isLoading = false;
          });
        case _HistorySubView.fulfillment:
          final result = await widget.transport.fetchFulfillmentHistory(
            accessToken: widget.accessToken,
            filter: _currentFulfillmentFilter(),
          );
          if (!mounted) return;
          setState(() {
            _fulfillmentPage = result;
            _syncDefaultDatesIfBlank(result.fromDate, result.toDate);
            _isLoading = false;
          });
      }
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
        _errorMessage = 'Unable to load History right now. Please try again.';
      });
    }
  }

  void _syncDefaultDatesIfBlank(String fromDate, String toDate) {
    if (_fromController.text.trim().isEmpty) {
      _fromController.text = fromDate;
    }
    if (_toController.text.trim().isEmpty) {
      _toController.text = toDate;
    }
  }

  ChecklistHistoryFilter _currentChecklistFilter() {
    return ChecklistHistoryFilter(
      fromDate: _nullIfBlank(_fromController.text),
      toDate: _nullIfBlank(_toController.text),
      templateId: _selectedTemplateId,
      status: _selectedChecklistStatus,
      page: _page,
    );
  }

  TripHistoryFilter _currentTripFilter() {
    return TripHistoryFilter(
      fromDate: _nullIfBlank(_fromController.text),
      toDate: _nullIfBlank(_toController.text),
      vehicleId: _selectedVehicleId,
      driverStaffId: _selectedDriverId,
      purpose: _selectedTripPurpose,
      stage: _selectedTripStage,
      page: _page,
    );
  }

  FulfillmentHistoryFilter _currentFulfillmentFilter() {
    return FulfillmentHistoryFilter(
      fromDate: _nullIfBlank(_fromController.text),
      toDate: _nullIfBlank(_toController.text),
      search: _nullIfBlank(_searchController.text),
      status: _selectedOrderStatus,
      hasVariancesOnly: _hasVariancesOnly,
      page: _page,
    );
  }

  String? _nullIfBlank(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _selectSubView(_HistorySubView next) {
    if (_subView == next) return;
    setState(() {
      _subView = next;
      _page = 1;
      _errorMessage = null;
      _exportMessage = null;
    });
    unawaited(_loadCurrentSubView());
  }

  void _applyFilters() {
    setState(() {
      _page = 1;
      _exportMessage = null;
    });
    unawaited(_loadCurrentSubView());
  }

  void _resetFilters() {
    setState(() {
      _fromController.clear();
      _toController.clear();
      _searchController.clear();
      _selectedTemplateId = null;
      _selectedChecklistStatus = null;
      _selectedVehicleId = null;
      _selectedDriverId = null;
      _selectedTripPurpose = null;
      _selectedTripStage = null;
      _selectedOrderStatus = null;
      _hasVariancesOnly = false;
      _page = 1;
      _exportMessage = null;
    });
    unawaited(_loadCurrentSubView());
  }

  void _goToPage(int nextPage) {
    if (nextPage < 1 || _isLoading) return;
    setState(() {
      _page = nextPage;
    });
    unawaited(_loadCurrentSubView());
  }

  Future<void> _exportCsv() async {
    if (_isExporting) return;
    setState(() {
      _isExporting = true;
      _errorMessage = null;
      _exportMessage = null;
    });

    final saver = CsvFileSaverScope.maybeOf(context);
    try {
      final export = switch (_subView) {
        _HistorySubView.checklists =>
          await widget.transport.exportChecklistHistoryCsv(
            accessToken: widget.accessToken,
            filter: _currentChecklistFilter(),
          ),
        _HistorySubView.trips => await widget.transport.exportTripHistoryCsv(
            accessToken: widget.accessToken,
            filter: _currentTripFilter(),
          ),
        _HistorySubView.fulfillment =>
          await widget.transport.exportFulfillmentHistoryCsv(
            accessToken: widget.accessToken,
            filter: _currentFulfillmentFilter(),
          ),
      };
      final savedTarget = await saver.saveCsv(
        filename: export.filename,
        csvContent: export.csvContent,
      );
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _exportMessage = 'Exported CSV: $savedTarget';
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _errorMessage = 'Unable to export CSV right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      key: const Key('manager_history_scroll_view'),
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Operations History',
                  style: theme.textTheme.headlineSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  'Filterable audit tables (30-day default) and RFC 4180 CSV '
                  'exports.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            FilledButton.icon(
              key: const Key('history_export_csv_button'),
              onPressed: _isExporting ? null : _exportCsv,
              icon: _isExporting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download),
              label: const Text('Export CSV'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _HistorySubView.values.map((view) {
            return ChoiceChip(
              key: Key('history_subview_${view.name}'),
              label: Text(view.label),
              selected: _subView == view,
              onSelected: (_) => _selectSubView(view),
            );
          }).toList(growable: false),
        ),
        const SizedBox(height: 16),
        _buildFilterBar(theme),
        if (_exportMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Material(
            key: const Key('history_export_success_banner'),
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _exportMessage!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
        ],
        if (_errorMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Material(
            key: const Key('history_error_banner'),
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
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
        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          _buildActiveTable(theme),
      ],
    );
  }

  Widget _buildFilterBar(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 150,
              child: TextField(
                key: const Key('history_from_date_field'),
                controller: _fromController,
                decoration: const InputDecoration(
                  labelText: 'From (YYYY-MM-DD)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            SizedBox(
              width: 150,
              child: TextField(
                key: const Key('history_to_date_field'),
                controller: _toController,
                decoration: const InputDecoration(
                  labelText: 'To (YYYY-MM-DD)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            ..._buildDomainFilters(),
            FilledButton.tonal(
              key: const Key('history_apply_filters_button'),
              onPressed: _applyFilters,
              child: const Text('Apply'),
            ),
            TextButton(
              key: const Key('history_reset_filters_button'),
              onPressed: _resetFilters,
              child: const Text('Reset'),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildDomainFilters() {
    switch (_subView) {
      case _HistorySubView.checklists:
        return <Widget>[
          SizedBox(
            width: 210,
            child: DropdownButtonFormField<String?>(
              key: const Key('history_checklist_template_dropdown'),
              initialValue: _selectedTemplateId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Checklist Template',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(
                  child: Text('All Templates'),
                ),
                ..._templates.map(
                  (t) => DropdownMenuItem<String?>(
                    value: t.id,
                    child: Text(t.title, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (value) => setState(() => _selectedTemplateId = value),
            ),
          ),
          SizedBox(
            width: 180,
            child: DropdownButtonFormField<ChecklistRunStatus?>(
              key: const Key('history_checklist_status_dropdown'),
              initialValue: _selectedChecklistStatus,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Status',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<ChecklistRunStatus?>>[
                const DropdownMenuItem<ChecklistRunStatus?>(
                  child: Text('All Statuses'),
                ),
                ...ChecklistRunStatus.values.map(
                  (status) => DropdownMenuItem<ChecklistRunStatus?>(
                    value: status,
                    child: Text(status.displayName),
                  ),
                ),
              ],
              onChanged: (value) =>
                  setState(() => _selectedChecklistStatus = value),
            ),
          ),
        ];

      case _HistorySubView.trips:
        return <Widget>[
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<String?>(
              key: const Key('history_trip_vehicle_dropdown'),
              initialValue: _selectedVehicleId,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Vehicle',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<String?>>[
                const DropdownMenuItem<String?>(child: Text('All Vehicles')),
                ..._vehicles.map(
                  (v) => DropdownMenuItem<String?>(
                    value: v.id,
                    child: Text(v.name, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
              onChanged: (value) => setState(() => _selectedVehicleId = value),
            ),
          ),
          if (_driversById.isNotEmpty)
            SizedBox(
              width: 190,
              child: DropdownButtonFormField<String?>(
                key: const Key('history_trip_driver_dropdown'),
                initialValue: _selectedDriverId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Driver',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(child: Text('All Drivers')),
                  ...(_driversById.entries.toList()
                        ..sort((a, b) => a.value.compareTo(b.value)))
                      .map(
                    (entry) => DropdownMenuItem<String?>(
                      value: entry.key,
                      child: Text(
                        entry.value,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _selectedDriverId = value),
              ),
            ),
          SizedBox(
            width: 190,
            child: DropdownButtonFormField<TripPurpose?>(
              key: const Key('history_trip_purpose_dropdown'),
              initialValue: _selectedTripPurpose,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Trip Purpose',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<TripPurpose?>>[
                const DropdownMenuItem<TripPurpose?>(
                  child: Text('All Purposes'),
                ),
                ...TripPurpose.values.map(
                  (p) => DropdownMenuItem<TripPurpose?>(
                    value: p,
                    child: Text(p.displayName),
                  ),
                ),
              ],
              onChanged: (value) =>
                  setState(() => _selectedTripPurpose = value),
            ),
          ),
          SizedBox(
            width: 170,
            child: DropdownButtonFormField<TripStage?>(
              key: const Key('history_trip_stage_dropdown'),
              initialValue: _selectedTripStage,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Stage',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<TripStage?>>[
                const DropdownMenuItem<TripStage?>(child: Text('All Stages')),
                ...historicalTripStages.map(
                  (stage) => DropdownMenuItem<TripStage?>(
                    value: stage,
                    child: Text(stage.displayName),
                  ),
                ),
              ],
              onChanged: (value) => setState(() => _selectedTripStage = value),
            ),
          ),
        ];

      case _HistorySubView.fulfillment:
        return <Widget>[
          SizedBox(
            width: 220,
            child: TextField(
              key: const Key('history_fulfillment_search_field'),
              controller: _searchController,
              decoration: const InputDecoration(
                labelText: 'Order # or Client',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          SizedBox(
            width: 180,
            child: DropdownButtonFormField<CateringOrderStatus?>(
              key: const Key('history_fulfillment_status_dropdown'),
              initialValue: _selectedOrderStatus,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Status',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: <DropdownMenuItem<CateringOrderStatus?>>[
                const DropdownMenuItem<CateringOrderStatus?>(
                  child: Text('All Statuses'),
                ),
                ...CateringOrderStatus.values
                    .where((s) => s != CateringOrderStatus.draft)
                    .map(
                      (status) => DropdownMenuItem<CateringOrderStatus?>(
                        value: status,
                        child: Text(status.displayName),
                      ),
                    ),
              ],
              onChanged: (value) =>
                  setState(() => _selectedOrderStatus = value),
            ),
          ),
          FilterChip(
            key: const Key('history_has_variances_only_toggle'),
            label: const Text('Has Variances Only'),
            selected: _hasVariancesOnly,
            onSelected: (selected) {
              setState(() => _hasVariancesOnly = selected);
              _applyFilters();
            },
          ),
        ];
    }
  }

  Widget _buildActiveTable(ThemeData theme) {
    switch (_subView) {
      case _HistorySubView.checklists:
        final page = _checklistPage;
        if (page == null || page.items.isEmpty) {
          return _buildEmptyState(
            theme,
            'No Checklist Runs match the selected filters.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildPaginationBar(
              theme,
              page: page.page,
              pageSize: page.pageSize,
              itemCount: page.items.length,
              totalCount: page.totalCount,
              hasNextPage: page.hasNextPage,
            ),
            const SizedBox(height: 8),
            Card(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const <DataColumn>[
                    DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Checklist Template')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Due Time')),
                    DataColumn(label: Text('Completed Time')),
                    DataColumn(label: Text('Lateness')),
                    DataColumn(label: Text('Completion')),
                    DataColumn(label: Text('Contributing Staff')),
                    DataColumn(label: Text('Out-of-Range')),
                  ],
                  rows: page.items.map((row) {
                    return DataRow(
                      cells: <DataCell>[
                        DataCell(Text(row.scheduledDate)),
                        DataCell(Text(row.templateTitle)),
                        DataCell(Text(row.status.displayName)),
                        DataCell(Text(_formatTimestamp(row.dueAtUtc))),
                        DataCell(Text(_formatTimestamp(row.completedAtUtc))),
                        DataCell(
                          Text(
                            row.latenessMinutes == null
                                ? '—'
                                : (row.latenessMinutes == 0
                                    ? 'On time'
                                    : '+${row.latenessMinutes}m'),
                          ),
                        ),
                        DataCell(
                          Text(
                            '${row.completedItemCount}/${row.totalItemCount}',
                          ),
                        ),
                        DataCell(
                          Text(
                            row.contributingStaffNames.isEmpty
                                ? '—'
                                : row.contributingStaffNames.join(', '),
                          ),
                        ),
                        DataCell(Text('${row.outOfRangeCount}')),
                      ],
                    );
                  }).toList(growable: false),
                ),
              ),
            ),
          ],
        );

      case _HistorySubView.trips:
        final page = _tripPage;
        if (page == null || page.items.isEmpty) {
          return _buildEmptyState(
            theme,
            'No historical Trips match the selected filters.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildPaginationBar(
              theme,
              page: page.page,
              pageSize: page.pageSize,
              itemCount: page.items.length,
              totalCount: page.totalCount,
              hasNextPage: page.hasNextPage,
            ),
            const SizedBox(height: 8),
            Card(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const <DataColumn>[
                    DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Vehicle')),
                    DataColumn(label: Text('Driver')),
                    DataColumn(label: Text('Trip Purpose')),
                    DataColumn(label: Text('Stage')),
                    DataColumn(label: Text('Odometer (km)')),
                    DataColumn(label: Text('Distance (km)')),
                    DataColumn(label: Text('Stops / Orders')),
                    DataColumn(label: Text('Flags')),
                    DataColumn(label: Text('Force-Close Note')),
                  ],
                  rows: page.items.map((row) {
                    final startOdo = row.startOdometer?.toString() ?? '—';
                    final endOdo = row.endOdometer?.toString() ?? '—';
                    final odo = '$startOdo → $endOdo';
                    final joinedOrders = row.linkedOrderNumbers.join(', ');
                    final orders = row.linkedOrderNumbers.isEmpty
                        ? '${row.stopCount} stops'
                        : '${row.stopCount} ($joinedOrders)';
                    return DataRow(
                      cells: <DataCell>[
                        DataCell(Text(row.tripDate)),
                        DataCell(Text(row.vehicleName)),
                        DataCell(Text(row.driverName)),
                        DataCell(Text(row.purpose.displayName)),
                        DataCell(Text(row.stage.displayName)),
                        DataCell(Text(odo)),
                        DataCell(
                          Text(
                            row.totalDistanceKm == null
                                ? '—'
                                : '${row.totalDistanceKm} km',
                          ),
                        ),
                        DataCell(Text(orders)),
                        DataCell(Text('${row.conditionFlagCount}')),
                        DataCell(Text(row.forceCloseNote ?? '—')),
                      ],
                    );
                  }).toList(growable: false),
                ),
              ),
            ),
          ],
        );

      case _HistorySubView.fulfillment:
        final page = _fulfillmentPage;
        if (page == null || page.items.isEmpty) {
          return _buildEmptyState(
            theme,
            'No Catering Orders match the selected filters.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildPaginationBar(
              theme,
              page: page.page,
              pageSize: page.pageSize,
              itemCount: page.items.length,
              totalCount: page.totalCount,
              hasNextPage: page.hasNextPage,
            ),
            const SizedBox(height: 8),
            Card(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const <DataColumn>[
                    DataColumn(label: Text('Order #')),
                    DataColumn(label: Text('Client')),
                    DataColumn(label: Text('Type')),
                    DataColumn(label: Text('Status')),
                    DataColumn(label: Text('Handoff')),
                    DataColumn(label: Text('Packed')),
                    DataColumn(label: Text('Loaded')),
                    DataColumn(label: Text('Delivered')),
                    DataColumn(label: Text('Picked Up')),
                    DataColumn(label: Text('Delta')),
                    DataColumn(label: Text('Variances')),
                  ],
                  rows: page.items.map((row) {
                    final deltaText = switch (row.fulfillmentDeltaMinutes) {
                      null => '—',
                      0 => 'On time',
                      final int m when m > 0 => '+${m}m late',
                      final int m => '${m}m early',
                    };
                    final varianceText = row.varianceCount == 0
                        ? 'None'
                        : '${row.varianceCount} (${row.varianceSummary ?? ''})';
                    return DataRow(
                      cells: <DataCell>[
                        DataCell(Text(row.orderNumber)),
                        DataCell(Text(row.clientName)),
                        DataCell(Text(row.fulfillmentType.displayName)),
                        DataCell(Text(row.status.displayName)),
                        DataCell(Text(_formatTimestamp(row.handoffAtUtc))),
                        DataCell(Text(_formatTimestamp(row.packedAtUtc))),
                        DataCell(Text(_formatTimestamp(row.loadedAtUtc))),
                        DataCell(Text(_formatTimestamp(row.deliveredAtUtc))),
                        DataCell(Text(_formatTimestamp(row.pickedUpAtUtc))),
                        DataCell(Text(deltaText)),
                        DataCell(Text(varianceText)),
                      ],
                    );
                  }).toList(growable: false),
                ),
              ),
            ),
          ],
        );
    }
  }

  String _formatTimestamp(DateTime? utc) {
    if (utc == null) return '—';
    final local = utc.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi';
  }

  Widget _buildEmptyState(ThemeData theme, String message) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, style: theme.textTheme.bodyLarge),
      ),
    );
  }

  Widget _buildPaginationBar(
    ThemeData theme, {
    required int page,
    required int pageSize,
    required int itemCount,
    required int totalCount,
    required bool hasNextPage,
  }) {
    final start = ((page - 1) * pageSize) + 1;
    final end = start + itemCount - 1;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(
          'Showing $start–$end of $totalCount (Page $page)',
          key: const Key('history_pagination_summary'),
          style: theme.textTheme.bodyMedium,
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            OutlinedButton(
              key: const Key('history_prev_page_button'),
              onPressed: page > 1 ? () => _goToPage(page - 1) : null,
              child: const Text('Previous'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('history_next_page_button'),
              onPressed: hasNextPage ? () => _goToPage(page + 1) : null,
              child: const Text('Next'),
            ),
          ],
        ),
      ],
    );
  }
}
