import 'dart:async';

import 'package:kitchen_hero_app/src/driver/non_delivery_trip_dialogs.dart';
import 'package:kitchen_hero_app/src/fleet/condition_report_form_dialog.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Driver** workspace mounted inside `AdaptiveShell` for individual
/// `Driver` **Staff Member** sessions.
///
/// Supports standalone **Vehicle** **Condition Report** filing, viewing
/// Manager-assigned **Trips**, and running end-to-end authorized non-delivery
/// **Trips** (`supply_run`, `vehicle_maintenance`, `other_authorized`) with
/// pre/post-trip condition checks and monotonic `km` odometer logging.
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
  List<Trip> _trips = const <Trip>[];
  String? _statusMessage;
  String? _errorMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;

  Trip? get _activeTrip {
    for (final trip in _trips) {
      if (trip.stage.isActive) return trip;
    }
    return null;
  }

  List<Vehicle> get _parkedActiveVehicles => _vehicles
      .where((v) => v.isActive && v.status == VehicleStatus.parked)
      .toList(growable: false);

  List<Trip> get _assignedTrips => _trips
      .where((t) => t.stage == TripStage.assigned)
      .toList(growable: false);

  List<Trip> get _recentCompletedTrips =>
      _trips.where((t) => t.stage.isTerminal).take(5).toList(growable: false);

  @override
  void initState() {
    super.initState();
    unawaited(_loadDriverState());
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
            unawaited(_loadDriverState());
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant DriverWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadDriverState());
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    super.dispose();
  }

  Future<void> _loadDriverState({bool clearError = true}) async {
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.transport.listVehicles(accessToken: widget.accessToken),
        widget.transport.listTrips(accessToken: widget.accessToken),
      ]);
      if (!mounted) return;
      setState(() {
        _vehicles = results[0] as List<Vehicle>;
        _trips = results[1] as List<Trip>;
        if (clearError) {
          _errorMessage = null;
        }
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openReportVehicleIssue() async {
    if (_vehicles.isEmpty) {
      await _loadDriverState();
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
      await _loadDriverState();
    }
  }

  Future<void> _openStartNonDeliveryTrip() async {
    if (_vehicles.isEmpty) {
      await _loadDriverState();
    }
    if (!mounted) return;

    final outcome = await showDialog<({Trip? trip, String? lockedOutMessage})>(
      context: context,
      builder: (_) => StartNonDeliveryTripDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        availableVehicles: _parkedActiveVehicles,
      ),
    );
    if (outcome == null || !mounted) return;

    if (outcome.lockedOutMessage != null) {
      setState(() {
        _errorMessage = outcome.lockedOutMessage;
        _statusMessage = null;
      });
      await _loadDriverState(clearError: false);
      return;
    }

    final started = outcome.trip;
    if (started != null) {
      setState(() {
        _errorMessage = null;
        _statusMessage = 'Started ${started.purpose.displayName} Trip on '
            '${started.vehicleName} (${started.startOdometer} km).';
      });
      await _loadDriverState();
    }
  }

  Future<void> _openParkTrip(Trip trip) async {
    final parked = await showDialog<Trip>(
      context: context,
      builder: (_) => ParkTripDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        trip: trip,
      ),
    );
    if (parked != null && mounted) {
      setState(() {
        _errorMessage = null;
        _statusMessage = parked.vehicleStatus == VehicleStatus.outOfService
            ? 'Trip parked at ${parked.endOdometer} km. '
                '${parked.vehicleName} locked Out of Service.'
            : 'Trip parked at ${parked.endOdometer} km. '
                '${parked.vehicleName} is now Parked.';
      });
      await _loadDriverState();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleNames =
        widget.staffMember.roles.map((role) => role.displayName).join(', ');
    final activeTrip = _activeTrip;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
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
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: <Widget>[
                          if (activeTrip == null)
                            FilledButton.icon(
                              key:
                                  const Key('driver_start_non_delivery_button'),
                              onPressed: _parkedActiveVehicles.isEmpty
                                  ? null
                                  : _openStartNonDeliveryTrip,
                              icon: const Icon(Icons.directions_car_outlined),
                              label: const Text('Start Non-Delivery Trip'),
                            ),
                          FilledButton.tonalIcon(
                            key: const Key(
                              'driver_report_vehicle_issue_button',
                            ),
                            onPressed: _openReportVehicleIssue,
                            icon: const Icon(Icons.report_problem_outlined),
                            label: const Text('Report Vehicle Issue'),
                          ),
                        ],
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
              if (activeTrip != null) ...<Widget>[
                const SizedBox(height: 16),
                Card(
                  key: const Key('driver_active_trip_card'),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              'Active Trip',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(width: 8),
                            Chip(label: Text(activeTrip.stage.displayName)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${activeTrip.vehicleName} '
                          '(${activeTrip.vehicleLicensePlate}) • '
                          '${activeTrip.purpose.displayName}',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (activeTrip.purposeNote != null) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(activeTrip.purposeNote!),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          'Start Odometer: '
                          '${activeTrip.startOdometer ?? '—'} km',
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 16),
                        if (activeTrip.stage == TripStage.onNonDeliveryTrip ||
                            activeTrip.stage == TripStage.returning)
                          FilledButton.icon(
                            key: const Key('driver_park_trip_button'),
                            onPressed: () => _openParkTrip(activeTrip),
                            icon: const Icon(Icons.local_parking),
                            label: const Text('Park Vehicle'),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_assignedTrips.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Assigned Trips',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        ..._assignedTrips.map(
                          (trip) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              '${trip.vehicleName} '
                              '(${trip.vehicleLicensePlate}) '
                              '— ${trip.stops.length} stop(s)',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_recentCompletedTrips.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Recent Trips',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        ..._recentCompletedTrips.map(
                          (trip) {
                            final odoSuffix = trip.endOdometer == null
                                ? ''
                                : ' (${trip.endOdometer} km)';
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                '${trip.purpose.displayName} • '
                                '${trip.vehicleName} • '
                                '${trip.stage.displayName}$odoSuffix',
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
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
