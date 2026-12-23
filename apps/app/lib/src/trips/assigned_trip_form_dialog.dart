import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class _StopDraft {
  _StopDraft({
    String destinationLabel = '',
    String address = '',
    List<String>? orderIds,
  })  : destinationController = TextEditingController(text: destinationLabel),
        addressController = TextEditingController(text: address),
        selectedOrderIds = Set<String>.of(orderIds ?? const <String>[]);

  final TextEditingController destinationController;
  final TextEditingController addressController;
  final Set<String> selectedOrderIds;

  void dispose() {
    destinationController.dispose();
    addressController.dispose();
  }
}

/// Dialog used by **Managers** and **Admins** to create or edit an `assigned`
/// catering delivery **Trip** with `1..N` ordered multi-order **Trip Stops**.
class AssignedTripFormDialog extends StatefulWidget {
  const AssignedTripFormDialog({
    required this.transport,
    required this.accessToken,
    required this.vehicles,
    required this.drivers,
    required this.availableOrders,
    this.existingTrip,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final List<Vehicle> vehicles;
  final List<StaffMemberSummary> drivers;
  final List<CateringOrderSummary> availableOrders;
  final Trip? existingTrip;

  @override
  State<AssignedTripFormDialog> createState() => _AssignedTripFormDialogState();
}

class _AssignedTripFormDialogState extends State<AssignedTripFormDialog> {
  String? _selectedVehicleId;
  String? _selectedDriverId;
  final List<_StopDraft> _stopDrafts = <_StopDraft>[];
  bool _isSubmitting = false;
  String? _errorMessage;

  bool get _isEditing => widget.existingTrip != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingTrip;
    if (existing != null) {
      _selectedVehicleId =
          widget.vehicles.any((v) => v.id == existing.vehicleId)
              ? existing.vehicleId
              : (widget.vehicles.isNotEmpty ? widget.vehicles.first.id : null);
      _selectedDriverId =
          widget.drivers.any((d) => d.id == existing.driverStaffId)
              ? existing.driverStaffId
              : (widget.drivers.isNotEmpty ? widget.drivers.first.id : null);
      for (final stop in existing.stops) {
        _stopDrafts.add(
          _StopDraft(
            destinationLabel: stop.destinationLabel,
            address: stop.address,
            orderIds: stop.orders
                .map((order) => order.cateringOrderId)
                .toList(growable: false),
          ),
        );
      }
    } else {
      if (widget.vehicles.isNotEmpty) {
        _selectedVehicleId = widget.vehicles.first.id;
      }
      if (widget.drivers.isNotEmpty) {
        _selectedDriverId = widget.drivers.first.id;
      }
      _stopDrafts.add(_StopDraft());
    }
  }

  @override
  void dispose() {
    for (final draft in _stopDrafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void _addStop() {
    setState(() {
      _stopDrafts.add(_StopDraft());
    });
  }

  void _removeStop(int index) {
    if (_stopDrafts.length <= 1) return;
    setState(() {
      _stopDrafts.removeAt(index).dispose();
    });
  }

  void _toggleOrderOnStop(int stopIndex, CateringOrderSummary order) {
    setState(() {
      final draft = _stopDrafts[stopIndex];
      if (draft.selectedOrderIds.contains(order.id)) {
        draft.selectedOrderIds.remove(order.id);
      } else {
        // Ensure each Catering Order is selected on at most one stop.
        for (final other in _stopDrafts) {
          other.selectedOrderIds.remove(order.id);
        }
        draft.selectedOrderIds.add(order.id);
        if (draft.destinationController.text.trim().isEmpty) {
          draft.destinationController.text = order.clientName;
        }
        if (draft.addressController.text.trim().isEmpty &&
            order.deliveryAddress != null) {
          draft.addressController.text = order.deliveryAddress!;
        }
      }
    });
  }

  Future<void> _submit() async {
    if (_selectedVehicleId == null || _selectedDriverId == null) {
      setState(() {
        _errorMessage = 'Select both an active Vehicle and an active Driver.';
      });
      return;
    }

    final stopInputs = _stopDrafts
        .map(
          (draft) => TripStopInput(
            destinationLabel: draft.destinationController.text.trim(),
            address: draft.addressController.text.trim(),
            cateringOrderIds: draft.selectedOrderIds.toList(growable: false),
          ),
        )
        .toList(growable: false);

    final validationError = validateAssignedTripStops(stopInputs);
    if (validationError != null) {
      setState(() => _errorMessage = validationError.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final Trip saved;
      if (_isEditing) {
        saved = await widget.transport.updateAssignedTrip(
          accessToken: widget.accessToken,
          tripId: widget.existingTrip!.id,
          request: UpdateAssignedTripRequest(
            vehicleId: _selectedVehicleId!,
            driverStaffId: _selectedDriverId!,
            stops: stopInputs,
          ),
        );
      } else {
        saved = await widget.transport.createAssignedTrip(
          accessToken: widget.accessToken,
          request: CreateAssignedTripRequest(
            vehicleId: _selectedVehicleId!,
            driverStaffId: _selectedDriverId!,
            stops: stopInputs,
          ),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = error.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(_isEditing ? 'Edit Assigned Trip' : 'Assign Delivery Trip'),
      content: SizedBox(
        width: 560,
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
              DropdownButtonFormField<String>(
                key: const Key('trip_form_vehicle_dropdown'),
                initialValue: _selectedVehicleId,
                decoration: const InputDecoration(
                  labelText: 'Vehicle',
                  border: OutlineInputBorder(),
                ),
                items: widget.vehicles
                    .map(
                      (vehicle) => DropdownMenuItem<String>(
                        value: vehicle.id,
                        child: Text(
                          '${vehicle.name} (${vehicle.licensePlate}) — '
                          '${vehicle.status.displayName}',
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _isSubmitting
                    ? null
                    : (value) => setState(() => _selectedVehicleId = value),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('trip_form_driver_dropdown'),
                initialValue: _selectedDriverId,
                decoration: const InputDecoration(
                  labelText: 'Driver',
                  border: OutlineInputBorder(),
                ),
                items: widget.drivers
                    .map(
                      (driver) => DropdownMenuItem<String>(
                        value: driver.id,
                        child: Text(driver.displayName),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _isSubmitting
                    ? null
                    : (value) => setState(() => _selectedDriverId = value),
              ),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Text('Trip Stops', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  TextButton.icon(
                    key: const Key('trip_form_add_stop_button'),
                    onPressed: _isSubmitting ? null : _addStop,
                    icon: const Icon(Icons.add),
                    label: const Text('Add Stop'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < _stopDrafts.length; i++)
                _buildStopCard(context, i),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('trip_form_submit_button'),
          onPressed: _isSubmitting ? null : _submit,
          child: Text(_isEditing ? 'Save Trip' : 'Assign Trip'),
        ),
      ],
    );
  }

  Widget _buildStopCard(BuildContext context, int index) {
    final theme = Theme.of(context);
    final draft = _stopDrafts[index];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  'Stop ${index + 1}',
                  style: theme.textTheme.titleSmall,
                ),
                const Spacer(),
                if (_stopDrafts.length > 1)
                  IconButton(
                    key: Key('trip_form_remove_stop_$index'),
                    tooltip: 'Remove Stop',
                    onPressed: _isSubmitting ? null : () => _removeStop(index),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('trip_form_stop_${index}_label'),
              controller: draft.destinationController,
              enabled: !_isSubmitting,
              decoration: const InputDecoration(
                labelText: 'Destination Label',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('trip_form_stop_${index}_address'),
              controller: draft.addressController,
              enabled: !_isSubmitting,
              decoration: const InputDecoration(
                labelText: 'Delivery Address',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Catering Orders',
              style: theme.textTheme.labelLarge,
            ),
            if (widget.availableOrders.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'No assignable delivery Catering Orders available.',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else
              ...widget.availableOrders.map((order) {
                final selected = draft.selectedOrderIds.contains(order.id);
                return CheckboxListTile(
                  key: Key('trip_form_stop_${index}_order_${order.id}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: selected,
                  onChanged: _isSubmitting
                      ? null
                      : (_) => _toggleOrderOnStop(index, order),
                  title: Text(
                    '${order.orderNumber} — ${order.clientName}',
                  ),
                  subtitle: Text(
                    order.deliveryAddress == null
                        ? order.status.displayName
                        : '${order.status.displayName} • '
                            '${order.deliveryAddress}',
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
