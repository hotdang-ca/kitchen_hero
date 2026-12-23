import 'dart:async';

import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/trips/assigned_trip_form_dialog.dart';
import 'package:kitchen_hero_app/src/trips/force_close_trip_dialog.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

enum _TripStageFilter {
  all('All'),
  assigned('Assigned'),
  active('Active'),
  completed('Completed');

  const _TripStageFilter(this.label);

  final String label;

  bool matches(TripStage stage) {
    return switch (this) {
      _TripStageFilter.all => true,
      _TripStageFilter.assigned => stage == TripStage.assigned,
      _TripStageFilter.active => stage.isActive,
      _TripStageFilter.completed => stage.isTerminal,
    };
  }
}

/// Isolated **Trips** tab pane inside `ManagerAdminWorkspace` for pre-assigning
/// delivery **Trips**, editing or cancelling `assigned` **Trips**, and
/// monitoring active **Trip** and **Trip Stop** stages.
class ManagerTripsTab extends StatefulWidget {
  const ManagerTripsTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ManagerTripsTab> createState() => _ManagerTripsTabState();
}

class _ManagerTripsTabState extends State<ManagerTripsTab> {
  List<Trip> _trips = const <Trip>[];
  List<Vehicle> _vehicles = const <Vehicle>[];
  List<StaffMemberSummary> _drivers = const <StaffMemberSummary>[];
  List<CateringOrderSummary> _deliveryOrders = const <CateringOrderSummary>[];
  _TripStageFilter _selectedFilter = _TripStageFilter.all;
  bool _isLoading = false;
  String? _errorMessage;
  String? _statusMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTripsData());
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
                  event.topic == EventTopic.orders) &&
              mounted) {
            unawaited(_loadTripsData(showSpinner: false));
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ManagerTripsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      unawaited(_loadTripsData());
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    super.dispose();
  }

  Future<void> _loadTripsData({bool showSpinner = true}) async {
    if (showSpinner) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        widget.transport.listTrips(accessToken: widget.accessToken),
        widget.transport.listVehicles(accessToken: widget.accessToken),
        widget.transport.listStaffMembers(accessToken: widget.accessToken),
        widget.transport.listCateringOrders(
          token: widget.accessToken,
          window: CateringOrderDateWindow.all,
        ),
      ]);
      if (!mounted) return;
      final trips = results[0] as List<Trip>;
      final vehicles = results[1] as List<Vehicle>;
      final staff = results[2] as List<StaffMemberSummary>;
      final ordersResp = results[3] as CateringOrderListResponse;

      setState(() {
        _trips = trips;
        _vehicles = vehicles.where((v) => v.isActive).toList(growable: false);
        _drivers = staff
            .where((s) => s.isActive && s.roles.contains(StaffRole.driver))
            .toList(growable: false);
        _deliveryOrders = ordersResp.orders
            .where(
              (o) =>
                  o.fulfillmentType == FulfillmentType.delivery &&
                  tripAssignableOrderStatuses.contains(o.status),
            )
            .toList(growable: false);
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

  List<CateringOrderSummary> _assignableOrdersFor({Trip? editingTrip}) {
    final assignedElsewhere = <String>{};
    for (final trip in _trips) {
      if (trip.stage == TripStage.cancelled) continue;
      if (editingTrip != null && trip.id == editingTrip.id) continue;
      for (final stop in trip.stops) {
        if (stop.stage == TripStopStage.skipped) continue;
        for (final order in stop.orders) {
          assignedElsewhere.add(order.cateringOrderId);
        }
      }
    }
    return _deliveryOrders
        .where((order) => !assignedElsewhere.contains(order.id))
        .toList(growable: false);
  }

  Future<void> _openTripForm({Trip? existingTrip}) async {
    final saved = await showDialog<Trip>(
      context: context,
      builder: (_) => AssignedTripFormDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        vehicles: _vehicles,
        drivers: _drivers,
        availableOrders: _assignableOrdersFor(editingTrip: existingTrip),
        existingTrip: existingTrip,
      ),
    );
    if (saved != null && mounted) {
      setState(() {
        _statusMessage = existingTrip == null
            ? 'Assigned Trip created for ${saved.driverName} '
                '(${saved.vehicleName}).'
            : 'Assigned Trip updated for ${saved.driverName}.';
      });
      await _loadTripsData(showSpinner: false);
    }
  }

  Future<void> _cancelTrip(Trip trip) async {
    try {
      await widget.transport.cancelAssignedTrip(
        accessToken: widget.accessToken,
        tripId: trip.id,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Trip cancelled and Catering Orders released.';
      });
      await _loadTripsData(showSpinner: false);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.error.message);
    }
  }

  Future<void> _openForceCloseDialog(Trip trip) async {
    final closed = await showDialog<Trip>(
      context: context,
      builder: (_) => ForceCloseTripDialog(
        transport: widget.transport,
        accessToken: widget.accessToken,
        trip: trip,
      ),
    );
    if (closed != null && mounted) {
      setState(() {
        _statusMessage = 'Trip force-closed for ${closed.vehicleName} '
            '(${closed.vehicleStatus.displayName}).';
      });
      await _loadTripsData(showSpinner: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filteredTrips = _trips
        .where((trip) => _selectedFilter.matches(trip.stage))
        .toList(growable: false);

    return SingleChildScrollView(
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
                  Text(
                    'Vehicle Trips',
                    style: theme.textTheme.headlineSmall,
                  ),
                  FilledButton.icon(
                    key: const Key('assign_delivery_trip_button'),
                    onPressed: _vehicles.isEmpty || _drivers.isEmpty
                        ? null
                        : _openTripForm,
                    icon: const Icon(Icons.add_road),
                    label: const Text('Assign Delivery Trip'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _TripStageFilter.values.map((filter) {
                  final count =
                      _trips.where((t) => filter.matches(t.stage)).length;
                  return FilterChip(
                    key: Key('trips_filter_${filter.name}'),
                    label: Text('${filter.label} ($count)'),
                    selected: _selectedFilter == filter,
                    onSelected: (_) {
                      setState(() => _selectedFilter = filter);
                    },
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 12),
              if (_statusMessage != null) ...<Widget>[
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
                const SizedBox(height: 12),
              ],
              if (_errorMessage != null) ...<Widget>[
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
                const SizedBox(height: 12),
              ],
              if (_isLoading && _trips.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (_trips.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No Trips recorded yet. Assign a catering delivery Trip '
                      'above to schedule a Vehicle and Driver.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else if (filteredTrips.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No ${_selectedFilter.label.toLowerCase()} Trips match '
                      'this filter.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                ...filteredTrips.map((trip) => _buildTripCard(context, trip)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTripCard(BuildContext context, Trip trip) {
    final theme = Theme.of(context);
    final completedStopsCount =
        trip.stops.where((s) => s.stage == TripStopStage.completed).length;
    final latestOdometer =
        trip.endOdometer ?? trip.lastRecordedOdometer ?? trip.startOdometer;

    return Card(
      key: Key('manager_trip_card_${trip.id}'),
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
                Chip(label: Text(trip.stage.displayName)),
                Chip(label: Text(trip.purpose.displayName)),
                Text(
                  '${trip.vehicleName} (${trip.vehicleLicensePlate})',
                  style: theme.textTheme.titleMedium,
                ),
                Text(
                  '• Driver: ${trip.driverName}',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
            if (trip.purposeNote != null &&
                trip.purposeNote!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'Note: ${trip.purposeNote}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (latestOdometer != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                trip.endOdometer != null
                    ? 'Odometer: Start ${trip.startOdometer ?? '—'} km • '
                        'Latest $latestOdometer km • '
                        'End ${trip.endOdometer} km'
                    : 'Odometer: Start ${trip.startOdometer ?? '—'} km • '
                        'Latest $latestOdometer km',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (trip.forceCloseNote != null &&
                trip.forceCloseNote!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                trip.forceClosedByStaffName != null
                    ? 'Force-Close Audit (${trip.forceClosedByStaffName}): '
                        '${trip.forceCloseNote}'
                    : 'Force-Close Audit: ${trip.forceCloseNote}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (trip.stops.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                'Stops: $completedStopsCount/${trip.stops.length} completed',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              ...trip.stops.map(
                (stop) {
                  final ordersText = stop.orders
                      .map(
                        (o) => '${o.clientName} '
                            '[${o.orderStatus.displayName}]',
                      )
                      .join(', ');
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Stop ${stop.sequence} [${stop.stage.displayName}]: '
                      '${stop.destinationLabel} (${stop.address}) — '
                      '$ordersText',
                      style: theme.textTheme.bodyMedium,
                    ),
                  );
                },
              ),
            ],
            if (trip.stage == TripStage.assigned) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: Key('edit_trip_button_${trip.id}'),
                    onPressed: () => _openTripForm(existingTrip: trip),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                  OutlinedButton.icon(
                    key: Key('cancel_trip_button_${trip.id}'),
                    onPressed: () => _cancelTrip(trip),
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('Cancel Trip'),
                  ),
                ],
              ),
            ],
            if (trip.stage.isActive) ...<Widget>[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  FilledButton.tonalIcon(
                    key: Key('force_close_trip_button_${trip.id}'),
                    onPressed: () => _openForceCloseDialog(trip),
                    icon: const Icon(Icons.gavel_outlined),
                    label: const Text('Force-Close Trip'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
