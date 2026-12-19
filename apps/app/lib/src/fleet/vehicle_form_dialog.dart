import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Admin dialog for creating or editing a bistro **Vehicle**.
class VehicleFormDialog extends StatefulWidget {
  const VehicleFormDialog({
    required this.transport,
    required this.accessToken,
    this.existingVehicle,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Vehicle? existingVehicle;

  @override
  State<VehicleFormDialog> createState() => _VehicleFormDialogState();
}

class _VehicleFormDialogState extends State<VehicleFormDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _plateController;
  late final TextEditingController _odometerController;
  late VehicleStatus _status;
  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.existingVehicle != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingVehicle;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _plateController =
        TextEditingController(text: existing?.licensePlate ?? '');
    _odometerController = TextEditingController(
      text: existing != null ? '${existing.currentOdometer}' : '0',
    );
    _status = existing?.status ?? VehicleStatus.parked;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _plateController.dispose();
    _odometerController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final plate = _plateController.text.trim();
    final odometer = int.tryParse(_odometerController.text.trim());

    if (name.isEmpty) {
      setState(() => _errorMessage = 'Vehicle name is required.');
      return;
    }
    if (plate.isEmpty) {
      setState(() => _errorMessage = 'License plate is required.');
      return;
    }
    if (odometer == null || odometer < 0) {
      setState(
        () => _errorMessage = 'Odometer must be an integer greater than or '
            'equal to 0.',
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final Vehicle saved;
      if (_isEditing) {
        final existing = widget.existingVehicle!;
        saved = await widget.transport.updateVehicle(
          accessToken: widget.accessToken,
          vehicleId: existing.id,
          request: UpdateVehicleRequest(
            name: name,
            licensePlate: plate,
            currentOdometer: odometer,
            status: existing.status == VehicleStatus.inTransit ? null : _status,
          ),
        );
      } else {
        saved = await widget.transport.createVehicle(
          accessToken: widget.accessToken,
          request: CreateVehicleRequest(
            name: name,
            licensePlate: plate,
            currentOdometer: odometer,
          ),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(saved);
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
    final isInTransit =
        widget.existingVehicle?.status == VehicleStatus.inTransit;

    return AlertDialog(
      title: Text(_isEditing ? 'Edit Vehicle' : 'Add Vehicle'),
      content: SizedBox(
        width: 440,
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
                    style: TextStyle(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const Key('vehicle_name_field'),
                controller: _nameController,
                enabled: !_isSaving,
                decoration: const InputDecoration(
                  labelText: 'Vehicle Name',
                  hintText: 'e.g., Catering Sprinter #1',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('vehicle_license_plate_field'),
                controller: _plateController,
                enabled: !_isSaving,
                decoration: const InputDecoration(
                  labelText: 'License Plate',
                  hintText: 'e.g., SHLY-101',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('vehicle_odometer_field'),
                controller: _odometerController,
                enabled: !_isSaving,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Current Odometer (km)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_isEditing) ...<Widget>[
                const SizedBox(height: 12),
                if (isInTransit)
                  const Text(
                    'Status: In Transit (managed automatically while on a '
                    'Trip).',
                  )
                else
                  DropdownButtonFormField<VehicleStatus>(
                    key: const Key('vehicle_status_dropdown'),
                    isExpanded: true,
                    initialValue: _status,
                    decoration: const InputDecoration(
                      labelText: 'Status',
                      border: OutlineInputBorder(),
                    ),
                    items: const <DropdownMenuItem<VehicleStatus>>[
                      DropdownMenuItem<VehicleStatus>(
                        value: VehicleStatus.parked,
                        child: Text('Parked'),
                      ),
                      DropdownMenuItem<VehicleStatus>(
                        value: VehicleStatus.outOfService,
                        child: Text('Out of Service'),
                      ),
                    ],
                    onChanged: _isSaving
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() => _status = value);
                            }
                          },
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
        FilledButton(
          key: const Key('vehicle_form_save_button'),
          onPressed: _isSaving ? null : _save,
          child: Text(_isSaving ? 'Saving...' : 'Save Vehicle'),
        ),
      ],
    );
  }
}
