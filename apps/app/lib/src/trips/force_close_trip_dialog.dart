import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Modal dialog enabling a **Manager** or **Admin** to force-close an active
/// **Trip** with a required audit note, optional closing odometer, and
/// explicit dispositions (`Mark Delivered` vs. `Return to Packed`) for every
/// incomplete **Trip Stop**.
class ForceCloseTripDialog extends StatefulWidget {
  const ForceCloseTripDialog({
    required this.transport,
    required this.accessToken,
    required this.trip,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Trip trip;

  @override
  State<ForceCloseTripDialog> createState() => _ForceCloseTripDialogState();
}

class _ForceCloseTripDialogState extends State<ForceCloseTripDialog> {
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _odometerController = TextEditingController();
  late final List<TripStop> _incompleteStops;
  late final Map<String, ForceCloseStopDisposition> _dispositions;

  bool _isSubmitting = false;
  String? _errorMessage;

  int get _minimumOdometer =>
      widget.trip.lastRecordedOdometer ?? widget.trip.vehicleCurrentOdometer;

  @override
  void initState() {
    super.initState();
    _incompleteStops = widget.trip.stops
        .where((stop) => !stop.stage.isTerminal)
        .toList(growable: false);
    _dispositions = <String, ForceCloseStopDisposition>{
      for (final stop in _incompleteStops)
        stop.id: ForceCloseStopDisposition.returnToPacked,
    };
  }

  @override
  void dispose() {
    _noteController.dispose();
    _odometerController.dispose();
    super.dispose();
  }

  void _applyBulkDisposition(ForceCloseStopDisposition disposition) {
    setState(() {
      for (final stop in _incompleteStops) {
        _dispositions[stop.id] = disposition;
      }
      _errorMessage = null;
    });
  }

  Future<void> _submit() async {
    final trimmedNote = _noteController.text.trim();
    int? parsedEndOdometer;
    final rawOdometer = _odometerController.text.trim();
    if (rawOdometer.isNotEmpty) {
      parsedEndOdometer = int.tryParse(rawOdometer);
      if (parsedEndOdometer == null) {
        setState(() {
          _errorMessage =
              'Closing odometer must be a whole integer reading in km.';
        });
        return;
      }
      final odoError = validateMonotonicOdometer(
        nextOdometer: parsedEndOdometer,
        minimumOdometer: _minimumOdometer,
        fieldLabel: 'Closing odometer',
      );
      if (odoError != null) {
        setState(() => _errorMessage = odoError.message);
        return;
      }
    }

    final request = ForceCloseTripRequest(
      forceCloseNote: trimmedNote,
      endOdometer: parsedEndOdometer,
      stopDispositions: _incompleteStops
          .map(
            (stop) => ForceCloseStopDispositionInput(
              stopId: stop.id,
              disposition: _dispositions[stop.id]!,
            ),
          )
          .toList(growable: false),
    );
    final validationError = validateForceCloseTripRequest(request);
    if (validationError != null) {
      setState(() => _errorMessage = validationError.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final closed = await widget.transport.forceCloseTrip(
        accessToken: widget.accessToken,
        tripId: widget.trip.id,
        request: request,
      );
      if (!mounted) return;
      Navigator.of(context).pop(closed);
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
    final trip = widget.trip;

    return AlertDialog(
      title: const Text('Force-Close Trip'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '${trip.vehicleName} (${trip.vehicleLicensePlate}) • '
                'Driver: ${trip.driverName} • ${trip.stage.displayName}',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              if (_errorMessage != null) ...<Widget>[
                Container(
                  key: const Key('force_close_error_banner'),
                  padding: const EdgeInsets.all(10),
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
                key: const Key('force_close_note_field'),
                controller: _noteController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Audit Note (Required)',
                  hintText: 'Explain why this Trip is being force-closed...',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('force_close_odometer_field'),
                controller: _odometerController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Closing Odometer (km, Optional)',
                  helperText: 'Leave blank to keep current reading '
                      '($_minimumOdometer km), or enter '
                      '>= $_minimumOdometer km.',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_incompleteStops.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Text(
                  'Incomplete Trip Stops (${_incompleteStops.length})',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton(
                      key: const Key('force_close_bulk_return_to_packed'),
                      onPressed: _isSubmitting
                          ? null
                          : () => _applyBulkDisposition(
                                ForceCloseStopDisposition.returnToPacked,
                              ),
                      child: const Text('All: Return to Packed'),
                    ),
                    OutlinedButton(
                      key: const Key('force_close_bulk_mark_delivered'),
                      onPressed: _isSubmitting
                          ? null
                          : () => _applyBulkDisposition(
                                ForceCloseStopDisposition.markDelivered,
                              ),
                      child: const Text('All: Mark Delivered'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ..._incompleteStops.map((stop) {
                  final selected = _dispositions[stop.id]!;
                  final orderNames =
                      stop.orders.map((o) => o.clientName).join(', ');
                  return Card(
                    key: Key('force_close_stop_card_${stop.id}'),
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Stop ${stop.sequence}: ${stop.destinationLabel} '
                            '(${stop.stage.displayName})',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${stop.address} • Orders: $orderNames',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: <Widget>[
                              ChoiceChip(
                                key: Key(
                                  'force_close_stop_${stop.id}_'
                                  'return_to_packed',
                                ),
                                label: const Text('Return to Packed'),
                                selected: selected ==
                                    ForceCloseStopDisposition.returnToPacked,
                                onSelected: _isSubmitting
                                    ? null
                                    : (_) => setState(() {
                                          _dispositions[stop.id] =
                                              ForceCloseStopDisposition
                                                  .returnToPacked;
                                        }),
                              ),
                              ChoiceChip(
                                key: Key(
                                  'force_close_stop_${stop.id}_mark_delivered',
                                ),
                                label: const Text('Mark Delivered'),
                                selected: selected ==
                                    ForceCloseStopDisposition.markDelivered,
                                onSelected: _isSubmitting
                                    ? null
                                    : (_) => setState(() {
                                          _dispositions[stop.id] =
                                              ForceCloseStopDisposition
                                                  .markDelivered;
                                        }),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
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
          key: const Key('force_close_submit_button'),
          onPressed: _isSubmitting ? null : _submit,
          child: Text(_isSubmitting ? 'Closing...' : 'Force-Close Trip'),
        ),
      ],
    );
  }
}
