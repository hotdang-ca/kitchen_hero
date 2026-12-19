import 'dart:async';

import 'package:kitchen_hero_app/src/fleet/condition_report_form_dialog.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Driver** workspace mounted inside `AdaptiveShell` for individual
/// `Driver` **Staff Member** sessions.
///
/// Supports standalone **Vehicle** **Condition Report** filing now, with
/// assigned **Trips**, ready delivery **Catering Orders**, **Loaded**
/// **Handoff** confirmation, multi-stop **Trip** progression, and non-delivery
/// **Trips** evolving here in subsequent Sprint 3 tickets.
class DriverWorkspace extends StatefulWidget {
  const DriverWorkspace({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<DriverWorkspace> createState() => _DriverWorkspaceState();
}

class _DriverWorkspaceState extends State<DriverWorkspace> {
  List<Vehicle> _vehicles = const <Vehicle>[];
  String? _statusMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVehicles());
  }

  @override
  void didUpdateWidget(covariant DriverWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadVehicles());
    }
  }

  Future<void> _loadVehicles() async {
    try {
      final vehicles = await widget.transport.listVehicles(
        accessToken: widget.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _vehicles = vehicles;
        _errorMessage = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openReportVehicleIssue() async {
    if (_vehicles.isEmpty) {
      await _loadVehicles();
    }
    if (!mounted) return;

    final created = await showDialog<ConditionReport>(
      context: context,
      builder: (_) => ConditionReportFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        vehicles: _vehicles,
      ),
    );
    if (created != null && mounted) {
      setState(() {
        _statusMessage = 'Condition Report submitted for '
            '${created.assetLabel ?? created.assetId} '
            '(${created.severity.displayName}).';
      });
      await _loadVehicles();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleNames =
        widget.staffMember.roles.map((role) => role.displayName).join(', ');

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Driver Workspace',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Assigned Trips, ready catering Handoffs, Trip Stops, '
                        'non-delivery outings, and Vehicle Condition Reports '
                        'will appear here.',
                        style: theme.textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const Key('driver_report_vehicle_issue_button'),
                        onPressed: _openReportVehicleIssue,
                        icon: const Icon(Icons.report_problem_outlined),
                        label: const Text('Report Vehicle Issue'),
                      ),
                      if (_statusMessage != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _statusMessage!,
                            style: TextStyle(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                      if (_errorMessage != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                      const Divider(height: 28),
                      Text(
                        'Signed in as ${widget.staffMember.displayName}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Roles: $roleNames',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              MediaUploadPreviewCard(
                transport: widget.transport,
                authToken: widget.accessToken,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
