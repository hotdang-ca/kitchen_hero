import 'dart:async';

import 'package:kitchen_hero_app/src/fleet/condition_report_form_dialog.dart';
import 'package:kitchen_hero_app/src/fleet/vehicle_form_dialog.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Fleet** tab pane inside `ManagerAdminWorkspace` for **Vehicle**
/// administration (`Admin` write, `Manager` read-only) and **Condition Report**
/// triage and resolution.
class ManagerFleetTab extends StatefulWidget {
  const ManagerFleetTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ManagerFleetTab> createState() => _ManagerFleetTabState();
}

class _ManagerFleetTabState extends State<ManagerFleetTab> {
  List<Vehicle> _vehicles = const <Vehicle>[];
  List<ConditionReport> _reports = const <ConditionReport>[];
  bool _includeInactiveVehicles = false;
  ConditionReportStatus? _statusFilter;
  bool _isLoading = false;
  String? _errorMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;

  bool get _isAdmin => widget.staffMember.hasRole(StaffRole.admin);

  @override
  void initState() {
    super.initState();
    unawaited(_loadFleet());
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
        _realtimeSubscription = controller.events.listen((event) {
          if (event.topic == EventTopic.trips && mounted) {
            unawaited(_loadFleet(showSpinner: false));
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ManagerFleetTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadFleet());
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    super.dispose();
  }

  Future<void> _loadFleet({bool showSpinner = true}) async {
    if (showSpinner) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final vehicles = await widget.transport.listVehicles(
        accessToken: widget.accessToken,
        includeInactive: _includeInactiveVehicles,
      );
      final reports = await widget.transport.listConditionReports(
        accessToken: widget.accessToken,
        status: _statusFilter,
      );
      if (!mounted) return;
      setState(() {
        _vehicles = vehicles;
        _reports = reports;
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

  Future<void> _openVehicleForm([Vehicle? existing]) async {
    final saved = await showDialog<Vehicle>(
      context: context,
      builder: (_) => VehicleFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        existingVehicle: existing,
      ),
    );
    if (saved != null && mounted) {
      await _loadFleet(showSpinner: false);
    }
  }

  Future<void> _toggleVehicleActive(Vehicle vehicle) async {
    try {
      if (vehicle.isActive) {
        await widget.transport.deactivateVehicle(
          accessToken: widget.accessToken,
          vehicleId: vehicle.id,
        );
      } else {
        await widget.transport.reactivateVehicle(
          accessToken: widget.accessToken,
          vehicleId: vehicle.id,
        );
      }
      if (!mounted) return;
      await _loadFleet(showSpinner: false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openCreateConditionReport() async {
    final created = await showDialog<ConditionReport>(
      context: context,
      builder: (_) => ConditionReportFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        vehicles: _vehicles,
      ),
    );
    if (created != null && mounted) {
      await _loadFleet(showSpinner: false);
    }
  }

  Future<void> _acknowledgeReport(ConditionReport report) async {
    try {
      await widget.transport.updateConditionReport(
        accessToken: widget.accessToken,
        reportId: report.id,
        request: const UpdateConditionReportRequest(
          status: ConditionReportStatus.acknowledged,
        ),
      );
      if (!mounted) return;
      await _loadFleet(showSpinner: false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openResolveReportDialog(ConditionReport report) async {
    Vehicle? linkedVehicle;
    for (final v in _vehicles) {
      if (v.id == report.assetId) {
        linkedVehicle = v;
        break;
      }
    }
    final isFinalOpenUnsafeReport =
        report.assetType == ConditionReportAssetType.vehicle &&
            report.severity == ConditionReportSeverity.unsafeDoNotUse &&
            report.status != ConditionReportStatus.resolved &&
            linkedVehicle != null &&
            linkedVehicle.status == VehicleStatus.outOfService &&
            linkedVehicle.openUnsafeReportCount <= 1;

    final resolved = await showDialog<ConditionReport>(
      context: context,
      builder: (_) => _ResolveConditionReportDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        report: report,
        offerReturnVehicleToParked: isFinalOpenUnsafeReport,
      ),
    );
    if (resolved != null && mounted) {
      await _loadFleet(showSpinner: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: () => _loadFleet(showSpinner: false),
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: <Widget>[
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Fleet & Condition Reports',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _isAdmin
                        ? 'Manage bistro Vehicles and resolve Vehicle '
                            'Condition Reports.'
                        : 'Vehicles are read-only for Managers. You can file, '
                            'acknowledge, and resolve Condition Reports.',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const Key('fleet_report_vehicle_issue_button'),
                    onPressed:
                        _vehicles.isEmpty ? null : _openCreateConditionReport,
                    icon: const Icon(Icons.report_problem_outlined),
                    label: const Text('Report Vehicle Issue'),
                  ),
                  if (_isAdmin)
                    FilledButton.icon(
                      key: const Key('fleet_add_vehicle_button'),
                      onPressed: _openVehicleForm,
                      icon: const Icon(Icons.add),
                      label: const Text('Add Vehicle'),
                    ),
                ],
              ),
            ],
          ),
          if (_errorMessage != null) ...<Widget>[
            const SizedBox(height: 16),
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
          ],
          if (_isLoading) ...<Widget>[
            const SizedBox(height: 24),
            const Center(child: CircularProgressIndicator()),
          ] else ...<Widget>[
            const SizedBox(height: 24),
            Row(
              children: <Widget>[
                Text('Vehicles', style: theme.textTheme.titleLarge),
                const Spacer(),
                if (_isAdmin)
                  FilterChip(
                    key: const Key('fleet_show_inactive_toggle'),
                    label: const Text('Show inactive'),
                    selected: _includeInactiveVehicles,
                    onSelected: (selected) {
                      setState(() => _includeInactiveVehicles = selected);
                      unawaited(_loadFleet(showSpinner: false));
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_vehicles.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No Vehicles registered yet.'),
                ),
              )
            else
              ..._vehicles.map((vehicle) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    vehicle.name,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Plate: ${vehicle.licensePlate} · '
                                    'Odometer: ${vehicle.currentOdometer} km',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                _VehicleStatusBadge(status: vehicle.status),
                                if (!vehicle.isActive)
                                  const Chip(label: Text('Inactive')),
                                if (vehicle.openUnsafeReportCount > 0)
                                  Chip(
                                    backgroundColor:
                                        theme.colorScheme.errorContainer,
                                    label: Text(
                                      '${vehicle.openUnsafeReportCount} '
                                      'Unsafe Open',
                                      style: TextStyle(
                                        color:
                                            theme.colorScheme.onErrorContainer,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        if (_isAdmin) ...<Widget>[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              OutlinedButton.icon(
                                key: Key('fleet_edit_vehicle_${vehicle.id}'),
                                onPressed: () => _openVehicleForm(vehicle),
                                icon: const Icon(Icons.edit_outlined),
                                label: const Text('Edit'),
                              ),
                              if (vehicle.isActive)
                                TextButton(
                                  key: Key(
                                    'fleet_deactivate_vehicle_${vehicle.id}',
                                  ),
                                  onPressed: () =>
                                      _toggleVehicleActive(vehicle),
                                  child: const Text('Deactivate'),
                                )
                              else
                                TextButton(
                                  key: Key(
                                    'fleet_reactivate_vehicle_${vehicle.id}',
                                  ),
                                  onPressed: () =>
                                      _toggleVehicleActive(vehicle),
                                  child: const Text('Reactivate'),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            const SizedBox(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text('Condition Reports', style: theme.textTheme.titleLarge),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('All'),
                  selected: _statusFilter == null,
                  onSelected: (_) {
                    setState(() => _statusFilter = null);
                    unawaited(_loadFleet(showSpinner: false));
                  },
                ),
                ...ConditionReportStatus.values.map((status) {
                  return ChoiceChip(
                    label: Text(status.displayName),
                    selected: _statusFilter == status,
                    onSelected: (_) {
                      setState(() => _statusFilter = status);
                      unawaited(_loadFleet(showSpinner: false));
                    },
                  );
                }),
              ],
            ),
            const SizedBox(height: 12),
            if (_reports.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No Condition Reports match the current filter.'),
                ),
              )
            else
              ..._reports.map((report) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              report.assetLabel ?? report.assetId,
                              style: theme.textTheme.titleMedium,
                            ),
                            _SeverityBadge(severity: report.severity),
                            Chip(label: Text(report.status.displayName)),
                            Chip(label: Text(report.checkPhase.displayName)),
                            if (report.photoMediaId != null)
                              const Chip(
                                avatar: Icon(Icons.photo_outlined, size: 16),
                                label: Text('Photo'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(report.description),
                        const SizedBox(height: 6),
                        Text(
                          'Reported by '
                          '${report.reportedByStaffName ?? ''
                              '${report.reportedByStaffId}'}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (report.resolutionNote != null) ...<Widget>[
                          const SizedBox(height: 6),
                          Text(
                            'Resolution: ${report.resolutionNote}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                        if (report.status !=
                            ConditionReportStatus.resolved) ...<Widget>[
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              if (report.status == ConditionReportStatus.open)
                                OutlinedButton(
                                  key: Key(
                                    'condition_report_acknowledge_${report.id}',
                                  ),
                                  onPressed: () => _acknowledgeReport(report),
                                  child: const Text('Acknowledge'),
                                ),
                              FilledButton(
                                key: Key(
                                  'condition_report_resolve_${report.id}',
                                ),
                                onPressed: () =>
                                    _openResolveReportDialog(report),
                                child: const Text('Resolve'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

class _VehicleStatusBadge extends StatelessWidget {
  const _VehicleStatusBadge({required this.status});

  final VehicleStatus status;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg) = switch (status) {
      VehicleStatus.parked => (
          colorScheme.secondaryContainer,
          colorScheme.onSecondaryContainer,
        ),
      VehicleStatus.inTransit => (
          colorScheme.primaryContainer,
          colorScheme.onPrimaryContainer,
        ),
      VehicleStatus.outOfService => (
          colorScheme.errorContainer,
          colorScheme.onErrorContainer,
        ),
    };
    return Chip(
      backgroundColor: bg,
      label: Text(status.displayName, style: TextStyle(color: fg)),
    );
  }
}

class _SeverityBadge extends StatelessWidget {
  const _SeverityBadge({required this.severity});

  final ConditionReportSeverity severity;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg) = switch (severity) {
      ConditionReportSeverity.minor => (
          colorScheme.surfaceContainerHighest,
          colorScheme.onSurfaceVariant,
        ),
      ConditionReportSeverity.needsAttention => (
          colorScheme.tertiaryContainer,
          colorScheme.onTertiaryContainer,
        ),
      ConditionReportSeverity.unsafeDoNotUse => (
          colorScheme.errorContainer,
          colorScheme.onErrorContainer,
        ),
    };
    return Chip(
      backgroundColor: bg,
      label: Text(severity.displayName, style: TextStyle(color: fg)),
    );
  }
}

class _ResolveConditionReportDialog extends StatefulWidget {
  const _ResolveConditionReportDialog({
    required this.transport,
    required this.accessToken,
    required this.report,
    required this.offerReturnVehicleToParked,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final ConditionReport report;
  final bool offerReturnVehicleToParked;

  @override
  State<_ResolveConditionReportDialog> createState() =>
      _ResolveConditionReportDialogState();
}

class _ResolveConditionReportDialogState
    extends State<_ResolveConditionReportDialog> {
  final TextEditingController _noteController = TextEditingController();
  late bool _returnVehicleToParked;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _returnVehicleToParked = widget.offerReturnVehicleToParked;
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
        reportId: widget.report.id,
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
              widget.report.description,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('condition_report_resolution_note_field'),
              controller: _noteController,
              maxLines: 3,
              enabled: !_isSaving,
              decoration: const InputDecoration(
                labelText: 'Resolution Note',
                hintText: 'Describe the repair or inspection completed',
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.offerReturnVehicleToParked) ...<Widget>[
              const SizedBox(height: 12),
              CheckboxListTile(
                key: const Key('condition_report_return_to_parked_checkbox'),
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
          key: const Key('condition_report_resolve_confirm_button'),
          onPressed: _isSaving ? null : _confirm,
          child: Text(_isSaving ? 'Resolving...' : 'Confirm Resolution'),
        ),
      ],
    );
  }
}
