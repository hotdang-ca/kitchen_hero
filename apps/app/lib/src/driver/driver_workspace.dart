import 'dart:async';

import 'package:kitchen_hero_app/src/driver/delivery_trip_dialogs.dart';
import 'package:kitchen_hero_app/src/driver/non_delivery_trip_dialogs.dart';
import 'package:kitchen_hero_app/src/fleet/condition_report_form_dialog.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Driver** workspace mounted inside `AdaptiveShell` for individual
/// `Driver` **Staff Member** sessions.
///
/// Supports viewing assigned **Trips** and ready (`packed`, unassigned)
/// delivery orders, pre-departure order adjustment, self-starting delivery
/// **Trips**, two-sided **Loaded** **Handoff** confirmation (with automatic
/// linked **Variance** on mismatch), big-button multi-stop progression
/// (allowing out-of-order stop execution), non-delivery **Trips**, standalone
/// **Condition Reports**, and clean **Returning** → **Parked** completion.
class DriverWorkspace extends StatefulWidget {
  const DriverWorkspace({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    this.gpsProvider,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;
  final DriverGpsProvider? gpsProvider;

  @override
  State<DriverWorkspace> createState() => _DriverWorkspaceState();
}

class _DriverWorkspaceState extends State<DriverWorkspace> {
  List<Vehicle> _vehicles = const <Vehicle>[];
  List<Trip> _trips = const <Trip>[];
  List<TripStopOrderSummary> _readyOrders = const <TripStopOrderSummary>[];
  String? _statusMessage;
  String? _errorMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;
  OfflineWriteQueueController? _offlineQueueController;
  StreamSubscription<OfflineQueueSyncedEvent>? _offlineSyncedSubscription;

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
          if ((event.topic == EventTopic.trips ||
                  event.topic == EventTopic.orders ||
                  event.topic == EventTopic.packaging) &&
              mounted) {
            unawaited(_loadDriverState());
          }
        });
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
            case OfflineMutationOperationType.startDeliveryTrip:
            case OfflineMutationOperationType.startAssignedTrip:
            case OfflineMutationOperationType.updateTripStop:
            case OfflineMutationOperationType.startNonDeliveryTrip:
            case OfflineMutationOperationType.parkTrip:
              unawaited(_loadDriverState());
            case OfflineMutationOperationType.updateChecklistRunItem:
            case OfflineMutationOperationType.acknowledgeRemovedPackItem:
            case OfflineMutationOperationType.updateKitchenReadiness:
            case OfflineMutationOperationType.resolvePackItem:
            case OfflineMutationOperationType.markOrderPacked:
            case OfflineMutationOperationType.recordClientPickup:
              break;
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
    unawaited(_offlineSyncedSubscription?.cancel());
    _offlineSyncedSubscription = null;
    super.dispose();
  }

  Future<void> _loadDriverState({bool clearError = true}) async {
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.transport.listVehicles(accessToken: widget.accessToken),
        widget.transport.listTrips(accessToken: widget.accessToken),
        widget.transport.listReadyDeliveryOrders(
          accessToken: widget.accessToken,
        ),
      ]);
      if (!mounted) return;
      setState(() {
        _vehicles = results[0] as List<Vehicle>;
        _trips = results[1] as List<Trip>;
        _readyOrders = results[2] as List<TripStopOrderSummary>;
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

  Future<void> _openAdjustAssignedTrip(Trip trip) async {
    final updated = await showDialog<Trip>(
      context: context,
      builder: (_) => AdjustAssignedTripDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        trip: trip,
        readyOrders: _readyOrders,
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _errorMessage = null;
        _statusMessage = 'Updated orders for assigned Trip on '
            '${updated.vehicleName}.';
      });
      await _loadDriverState();
    }
  }

  Future<void> _openLoadAndDepart({Trip? assignedTrip}) async {
    if (_vehicles.isEmpty) {
      await _loadDriverState();
    }
    if (!mounted) return;

    final outcome = await showDialog<({Trip? trip, String? lockedOutMessage})>(
      context: context,
      builder: (_) => LoadAndDepartTripDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        availableVehicles: _parkedActiveVehicles,
        assignedTrip: assignedTrip,
        readyOrders: _readyOrders,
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
        _statusMessage = 'Departed Catering Delivery Trip on '
            '${started.vehicleName} (${started.startOdometer} km).';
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

  Future<void> _markStopEnRoute(Trip trip, TripStop stop) async {
    try {
      const request = UpdateTripStopRequest(stage: TripStopStage.enRoute);
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (queue != null) {
        result = await queue.executeOrQueue<Trip>(
          operationType: OfflineMutationOperationType.updateTripStop,
          endpoint: 'PATCH ${tripStopPath(trip.id, stop.id)}',
          payload: <String, Object?>{
            'tripId': trip.id,
            'stopId': stop.id,
            'request': request.toJson(),
          },
          summary: 'En route to ${stop.destinationLabel}',
          execute: (idempotencyKey) => widget.transport.updateTripStop(
            accessToken: widget.accessToken,
            tripId: trip.id,
            stopId: stop.id,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.updateTripStop(
          accessToken: widget.accessToken,
          tripId: trip.id,
          stopId: stop.id,
          request: request,
        );
        result = OfflineMutationResult<Trip>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() {
          _errorMessage = null;
          _statusMessage = 'En route to ${stop.destinationLabel} saved offline '
              '— queued for sync.';
        });
        return;
      }
      setState(() {
        _errorMessage = null;
        _statusMessage = 'En route to ${stop.destinationLabel}.';
      });
      await _loadDriverState();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openArriveStop(Trip trip, TripStop stop) async {
    final updated = await showDialog<Trip>(
      context: context,
      builder: (_) => ArriveTripStopDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        trip: trip,
        stop: stop,
        gpsProvider: widget.gpsProvider,
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _errorMessage = null;
        _statusMessage = 'Arrived at ${stop.destinationLabel} '
            '(${updated.lastRecordedOdometer} km).';
      });
      await _loadDriverState();
    }
  }

  Future<void> _openCompleteStop(Trip trip, TripStop stop) async {
    final updated = await showDialog<Trip>(
      context: context,
      builder: (_) => CompleteTripStopDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        trip: trip,
        stop: stop,
        gpsProvider: widget.gpsProvider,
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _errorMessage = null;
        _statusMessage = updated.stage == TripStage.returning
            ? 'All Trip Stops completed — Returning to bistro to park.'
            : 'Completed delivery at ${stop.destinationLabel}.';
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
          constraints: const BoxConstraints(maxWidth: 720),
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
                          if (activeTrip == null) ...<Widget>[
                            FilledButton.icon(
                              key: const Key(
                                'driver_start_delivery_trip_button',
                              ),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 56),
                              ),
                              onPressed: (_parkedActiveVehicles.isEmpty ||
                                      _readyOrders.isEmpty)
                                  ? null
                                  : _openLoadAndDepart,
                              icon: const Icon(Icons.local_shipping_outlined),
                              label: const Text('Start Delivery Trip'),
                            ),
                            FilledButton.tonalIcon(
                              key:
                                  const Key('driver_start_non_delivery_button'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 56),
                              ),
                              onPressed: _parkedActiveVehicles.isEmpty
                                  ? null
                                  : _openStartNonDeliveryTrip,
                              icon: const Icon(Icons.directions_car_outlined),
                              label: const Text('Start Non-Delivery Trip'),
                            ),
                          ],
                          OutlinedButton.icon(
                            key: const Key(
                              'driver_report_vehicle_issue_button',
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 56),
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
                _buildActiveTripCard(theme, activeTrip),
              ],
              if (activeTrip == null && _assignedTrips.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                _buildAssignedTripsCard(theme),
              ],
              if (activeTrip == null) ...<Widget>[
                const SizedBox(height: 16),
                _buildReadyOrdersCard(theme),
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

  Widget _buildActiveTripCard(ThemeData theme, Trip activeTrip) {
    // Identify the next incomplete stop in sequence so it can be highlighted
    // as primary while still allowing out-of-order taps on any pending stop.
    String? nextSequencedStopId;
    for (final stop in activeTrip.stops) {
      if (!stop.stage.isTerminal) {
        nextSequencedStopId = stop.id;
        break;
      }
    }

    return Card(
      key: const Key('driver_active_trip_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text('Active Trip', style: theme.textTheme.titleLarge),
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
              'Start Odometer: ${activeTrip.startOdometer ?? '—'} km • '
              'Last Recorded: ${activeTrip.lastRecordedOdometer ?? '—'} km',
              style: theme.textTheme.bodyMedium,
            ),
            if (activeTrip.stops.isNotEmpty) ...<Widget>[
              const Divider(height: 24),
              Text('Trip Stops', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              ...activeTrip.stops.map(
                (stop) => _buildActiveStopCard(
                  theme,
                  trip: activeTrip,
                  stop: stop,
                  isNextSequenced: stop.id == nextSequencedStopId,
                ),
              ),
            ],
            if (activeTrip.stage == TripStage.onNonDeliveryTrip ||
                activeTrip.stage == TripStage.returning) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('driver_park_trip_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                ),
                onPressed: () => _openParkTrip(activeTrip),
                icon: const Icon(Icons.local_parking),
                label: const Text('Park Vehicle'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActiveStopCard(
    ThemeData theme, {
    required Trip trip,
    required TripStop stop,
    required bool isNextSequenced,
  }) {
    final highlightColor = isNextSequenced
        ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
        : null;

    return Card(
      key: Key('driver_stop_card_${stop.id}'),
      color: highlightColor,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  'Stop ${stop.sequence}: ${stop.destinationLabel}',
                  style: theme.textTheme.titleSmall,
                ),
                Chip(
                  label: Text(stop.stage.displayName),
                  visualDensity: VisualDensity.compact,
                ),
                if (isNextSequenced)
                  const Chip(
                    label: Text('Next Stop'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(stop.address, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            ...stop.orders.map(
              (order) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '• ${order.clientName} — '
                      '${formatOrderContainerSummary(order)} '
                      '(${order.orderStatus.displayName})',
                    ),
                    ...order.dietaryFlags.map(
                      (tag) => Chip(
                        label: Text(tag),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (stop.arrivalOdometer != null)
              Text(
                'Arrived at ${stop.arrivalOdometer} km',
                style: theme.textTheme.bodySmall,
              ),
            if (stop.deliveryNote != null)
              Text(
                'Note: ${stop.deliveryNote}',
                style: theme.textTheme.bodySmall,
              ),
            if (stop.deliveryPhotoMediaId != null)
              Text(
                'Delivery photo attached',
                style: theme.textTheme.bodySmall,
              ),
            if (!stop.stage.isTerminal &&
                trip.stage == TripStage.enRoute) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  if (stop.stage == TripStopStage.pending) ...<Widget>[
                    FilledButton.tonalIcon(
                      key: Key('stop_en_route_button_${stop.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 56),
                      ),
                      onPressed: () => _markStopEnRoute(trip, stop),
                      icon: const Icon(Icons.navigation_outlined),
                      label: const Text('En Route to Stop'),
                    ),
                    FilledButton.icon(
                      key: Key('stop_arrive_button_${stop.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 56),
                      ),
                      onPressed: () => _openArriveStop(trip, stop),
                      icon: const Icon(Icons.place_outlined),
                      label: const Text('Arrived at Stop'),
                    ),
                  ] else if (stop.stage == TripStopStage.enRoute)
                    FilledButton.icon(
                      key: Key('stop_arrive_button_${stop.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 56),
                      ),
                      onPressed: () => _openArriveStop(trip, stop),
                      icon: const Icon(Icons.place_outlined),
                      label: const Text('Arrived at Stop'),
                    )
                  else if (stop.stage == TripStopStage.arrived)
                    FilledButton.icon(
                      key: Key('stop_complete_button_${stop.id}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 56),
                      ),
                      onPressed: () => _openCompleteStop(trip, stop),
                      icon: const Icon(Icons.check_circle_outline),
                      label: const Text('Complete Stop'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAssignedTripsCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('My Assigned Trips', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            ..._assignedTrips.map((trip) {
              final allOrders =
                  trip.stops.expand((s) => s.orders).toList(growable: false);
              final allPacked = allOrders.isNotEmpty &&
                  allOrders.every(
                    (o) => o.orderStatus == CateringOrderStatus.packed,
                  );
              return Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${trip.vehicleName} (${trip.vehicleLicensePlate}) '
                        '— ${trip.stops.length} stop(s)',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      ...trip.stops.map(
                        (stop) {
                          final orderLabels = stop.orders
                              .map(
                                (o) => '${o.clientName} '
                                    '[${o.orderStatus.displayName}]',
                              )
                              .join(', ');
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              'Stop ${stop.sequence}: '
                              '${stop.destinationLabel} ($orderLabels)',
                            ),
                          );
                        },
                      ),
                      if (!allPacked) ...<Widget>[
                        const SizedBox(height: 4),
                        Text(
                          'Some orders are not packed yet. Drop unready orders '
                          'or wait for Packaging before departing.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: <Widget>[
                          OutlinedButton.icon(
                            key: Key('driver_adjust_trip_${trip.id}'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 56),
                            ),
                            onPressed: () => _openAdjustAssignedTrip(trip),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Adjust Orders'),
                          ),
                          FilledButton.icon(
                            key: Key('driver_load_depart_trip_${trip.id}'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 56),
                            ),
                            onPressed: allPacked
                                ? () => _openLoadAndDepart(assignedTrip: trip)
                                : null,
                            icon: const Icon(Icons.local_shipping_outlined),
                            label: const Text('Load & Depart'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildReadyOrdersCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('Ready Delivery Orders', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            if (_readyOrders.isEmpty)
              const Text('No packed unassigned delivery orders waiting.')
            else
              ..._readyOrders.map(
                (order) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${order.clientName} — '
                        '${formatOrderContainerSummary(order)}',
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        order.deliveryAddress ?? 'No delivery address',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (order.dietaryFlags.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: order.dietaryFlags
                              .map(
                                (tag) => Chip(
                                  label: Text(tag),
                                  visualDensity: VisualDensity.compact,
                                ),
                              )
                              .toList(growable: false),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
