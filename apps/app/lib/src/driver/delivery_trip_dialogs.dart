import 'package:kitchen_hero_app/src/driver/non_delivery_trip_dialogs.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/media_upload_status_widgets.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Best-effort one-shot GPS coordinate pair returned by an optional
/// [DriverGpsProvider]. Returning `null` is always non-blocking.
typedef DriverGpsCoordinates = ({double lat, double lng});

/// Optional callback that attempts a best-effort one-shot GPS lookup.
typedef DriverGpsProvider = Future<DriverGpsCoordinates?> Function();

/// Formats a **Catering Order**'s expected container count and optional
/// Hot/Cold/Dry breakdown for Driver loading views.
String formatOrderContainerSummary(TripStopOrderSummary order) {
  final total = order.packedContainerCount ?? 0;
  final parts = <String>[
    if ((order.hotContainerCount ?? 0) > 0) 'Hot ${order.hotContainerCount}',
    if ((order.coldContainerCount ?? 0) > 0) 'Cold ${order.coldContainerCount}',
    if ((order.dryContainerCount ?? 0) > 0) 'Dry ${order.dryContainerCount}',
  ];
  if (parts.isEmpty) {
    return '$total container(s)';
  }
  return '$total container(s) (${parts.join(' • ')})';
}

/// Dialog allowing the assigned **Driver** to drop unready orders or add
/// `packed` unassigned delivery orders to their `assigned` **Trip** prior to
/// departure.
class AdjustAssignedTripDialog extends StatefulWidget {
  const AdjustAssignedTripDialog({
    required this.transport,
    required this.accessToken,
    required this.trip,
    required this.readyOrders,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Trip trip;
  final List<TripStopOrderSummary> readyOrders;

  @override
  State<AdjustAssignedTripDialog> createState() =>
      _AdjustAssignedTripDialogState();
}

class _AdjustAssignedTripDialogState extends State<AdjustAssignedTripDialog> {
  late final List<TripStopOrderSummary> _attachedOrders;
  final Map<String, ({String label, String address})> _stopMetaByOrderId =
      <String, ({String label, String address})>{};
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _attachedOrders = <TripStopOrderSummary>[];
    for (final stop in widget.trip.stops) {
      for (final order in stop.orders) {
        _attachedOrders.add(order);
        _stopMetaByOrderId[order.cateringOrderId] = (
          label: stop.destinationLabel,
          address: stop.address,
        );
      }
    }
  }

  List<TripStopOrderSummary> get _availableToAdd {
    final attachedIds = _attachedOrders.map((o) => o.cateringOrderId).toSet();
    return widget.readyOrders
        .where((o) => !attachedIds.contains(o.cateringOrderId))
        .toList(growable: false);
  }

  void _dropOrder(String orderId) {
    setState(() {
      _attachedOrders.removeWhere((o) => o.cateringOrderId == orderId);
      _errorMessage = null;
    });
  }

  void _addReadyOrder(TripStopOrderSummary order) {
    setState(() {
      _attachedOrders.add(order);
      _stopMetaByOrderId[order.cateringOrderId] = (
        label: order.clientName,
        address: (order.deliveryAddress?.trim().isNotEmpty ?? false)
            ? order.deliveryAddress!.trim()
            : order.clientName,
      );
      _errorMessage = null;
    });
  }

  Future<void> _save() async {
    if (_attachedOrders.isEmpty) {
      setState(
        () => _errorMessage = 'Keep at least one Catering Order on the Trip.',
      );
      return;
    }

    // Group orders by (label, address) preserving order of appearance.
    final grouped =
        <String, ({String label, String address, List<String> ids})>{};
    for (final order in _attachedOrders) {
      final meta = _stopMetaByOrderId[order.cateringOrderId] ??
          (
            label: order.clientName,
            address: (order.deliveryAddress?.trim().isNotEmpty ?? false)
                ? order.deliveryAddress!.trim()
                : order.clientName,
          );
      final key = '${meta.label.toLowerCase()}|${meta.address.toLowerCase()}';
      final bucket = grouped.putIfAbsent(
        key,
        () => (label: meta.label, address: meta.address, ids: <String>[]),
      );
      bucket.ids.add(order.cateringOrderId);
    }

    final stops = grouped.values
        .map(
          (b) => TripStopInput(
            destinationLabel: b.label,
            address: b.address,
            cateringOrderIds: b.ids,
          ),
        )
        .toList(growable: false);

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final updated = await widget.transport.adjustAssignedTripStops(
        accessToken: widget.accessToken,
        tripId: widget.trip.id,
        request: AdjustAssignedTripStopsRequest(stops: stops),
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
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
    final available = _availableToAdd;

    return AlertDialog(
      title: const Text('Adjust Trip Orders'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Drop any unready Catering Order or add packed unassigned '
                'delivery orders before departing.',
                style: theme.textTheme.bodySmall,
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                buildTripDialogErrorBanner(theme, _errorMessage!),
              ],
              const SizedBox(height: 14),
              Text('Attached Orders', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              if (_attachedOrders.isEmpty)
                const Text('No orders currently attached.')
              else
                ..._attachedOrders.map(
                  (order) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(order.clientName),
                    subtitle: Text(
                      '${order.orderStatus.displayName} • '
                      '${order.deliveryAddress ?? 'No address'}',
                    ),
                    trailing: OutlinedButton(
                      key: Key('adjust_drop_order_${order.cateringOrderId}'),
                      onPressed: _isSubmitting
                          ? null
                          : () => _dropOrder(order.cateringOrderId),
                      child: const Text('Drop'),
                    ),
                  ),
                ),
              const Divider(height: 24),
              Text(
                'Ready Unassigned Delivery Orders',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              if (available.isEmpty)
                const Text('No additional packed delivery orders available.')
              else
                ...available.map(
                  (order) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(order.clientName),
                    subtitle: Text(
                      '${formatOrderContainerSummary(order)} • '
                      '${order.deliveryAddress ?? 'No address'}',
                    ),
                    trailing: FilledButton.tonal(
                      key: Key('adjust_add_order_${order.cateringOrderId}'),
                      onPressed:
                          _isSubmitting ? null : () => _addReadyOrder(order),
                      child: const Text('Add'),
                    ),
                  ),
                ),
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
          key: const Key('adjust_trip_save_button'),
          onPressed: _isSubmitting ? null : _save,
          child: Text(_isSubmitting ? 'Saving...' : 'Save Trip Orders'),
        ),
      ],
    );
  }
}

/// Pre-departure dialog for confirming per-order **Loaded** **Handoffs** (with
/// automatic linked **Variance** on container-count mismatch), pre-trip
/// **Vehicle** condition check, and start `km` odometer.
///
/// Supports both departing an `assigned` **Trip** (`assignedTrip != null`) and
/// self-starting a new delivery **Trip** from `readyOrders`
/// (`assignedTrip == null`).
class LoadAndDepartTripDialog extends StatefulWidget {
  const LoadAndDepartTripDialog({
    required this.transport,
    required this.accessToken,
    required this.availableVehicles,
    this.assignedTrip,
    this.readyOrders = const <TripStopOrderSummary>[],
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final List<Vehicle> availableVehicles;
  final Trip? assignedTrip;
  final List<TripStopOrderSummary> readyOrders;

  @override
  State<LoadAndDepartTripDialog> createState() =>
      _LoadAndDepartTripDialogState();
}

class _OrderLoadDraft {
  _OrderLoadDraft({required int initialCount})
      : countController = TextEditingController(text: initialCount.toString()),
        reasonController = TextEditingController();

  final TextEditingController countController;
  final TextEditingController reasonController;
  VarianceType? varianceType;

  void dispose() {
    countController.dispose();
    reasonController.dispose();
  }
}

class _LoadAndDepartTripDialogState extends State<LoadAndDepartTripDialog> {
  String? _selectedVehicleId;
  final Set<String> _selectedReadyOrderIds = <String>{};
  final Map<String, _OrderLoadDraft> _drafts = <String, _OrderLoadDraft>{};
  final TextEditingController _odometerController = TextEditingController();
  bool _conditionPassed = true;
  ConditionReportSeverity _severity = ConditionReportSeverity.minor;
  final TextEditingController _issueDescriptionController =
      TextEditingController();
  MediaObjectSummary? _attachedPhoto;
  MediaUploadRequest? _lastFailedPhotoUpload;
  bool _isUploadingPhoto = false;
  double? _photoUploadProgress;
  String? _photoErrorMessage;
  bool _isSubmitting = false;
  String? _errorMessage;

  bool get _isAssigned => widget.assignedTrip != null;

  List<TripStopOrderSummary> get _ordersToLoad {
    if (_isAssigned) {
      return widget.assignedTrip!.stops
          .expand((s) => s.orders)
          .toList(growable: false);
    }
    return widget.readyOrders
        .where((o) => _selectedReadyOrderIds.contains(o.cateringOrderId))
        .toList(growable: false);
  }

  Vehicle? get _selectedVehicle {
    for (final v in widget.availableVehicles) {
      if (v.id == _selectedVehicleId) return v;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (_isAssigned) {
      final trip = widget.assignedTrip!;
      _selectedVehicleId = trip.vehicleId;
      _odometerController.text = trip.vehicleCurrentOdometer.toString();
      for (final order in _ordersToLoad) {
        _drafts[order.cateringOrderId] = _OrderLoadDraft(
          initialCount: order.packedContainerCount ?? 1,
        );
      }
    } else if (widget.availableVehicles.isNotEmpty) {
      final first = widget.availableVehicles.first;
      _selectedVehicleId = first.id;
      _odometerController.text = first.currentOdometer.toString();
    }
  }

  @override
  void dispose() {
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    _odometerController.dispose();
    _issueDescriptionController.dispose();
    super.dispose();
  }

  void _toggleReadyOrder(TripStopOrderSummary order) {
    setState(() {
      if (_selectedReadyOrderIds.contains(order.cateringOrderId)) {
        _selectedReadyOrderIds.remove(order.cateringOrderId);
      } else {
        _selectedReadyOrderIds.add(order.cateringOrderId);
        _drafts.putIfAbsent(
          order.cateringOrderId,
          () => _OrderLoadDraft(initialCount: order.packedContainerCount ?? 1),
        );
      }
      _errorMessage = null;
    });
  }

  Future<void> _uploadSelectedPhoto(MediaUploadRequest selected) async {
    final compressor = MediaPipelineScope.compressorOf(context);
    setState(() {
      _isUploadingPhoto = true;
      _photoUploadProgress = null;
      _photoErrorMessage = null;
      _errorMessage = null;
    });
    try {
      final uploaded = await widget.transport.uploadMedia(
        token: widget.accessToken,
        request: selected,
        compressImage: compressor,
        onProgress: (fraction) {
          if (!mounted) return;
          setState(() => _photoUploadProgress = fraction);
        },
      );
      if (!mounted) return;
      setState(() {
        _attachedPhoto = uploaded;
        _lastFailedPhotoUpload = null;
        _isUploadingPhoto = false;
        _photoUploadProgress = null;
        _photoErrorMessage = null;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _isUploadingPhoto = false;
        _photoUploadProgress = null;
        _lastFailedPhotoUpload = selected;
        _photoErrorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to upload photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _attachPhoto() async {
    try {
      final selected = await MediaPipelineScope.pickMedia(
        context,
        kind: MediaPickKind.image,
      );
      if (selected == null || !mounted) return;
      await _uploadSelectedPhoto(selected);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _lastFailedPhotoUpload = null;
        _photoErrorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to select photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _submit() async {
    final orders = _ordersToLoad;
    if (orders.isEmpty) {
      setState(
        () => _errorMessage = 'Select at least one packed Catering Order.',
      );
      return;
    }

    for (final order in orders) {
      if (order.orderStatus != CateringOrderStatus.packed) {
        setState(
          () => _errorMessage = 'Order for ${order.clientName} is '
              '${order.orderStatus.displayName}. '
              'Drop unready orders or wait until packed before departing.',
        );
        return;
      }
    }

    final parsedOdometer = int.tryParse(_odometerController.text.trim());
    if (parsedOdometer == null) {
      setState(
        () => _errorMessage = 'Enter a valid integer start odometer in km.',
      );
      return;
    }
    final minOdometer = _isAssigned
        ? widget.assignedTrip!.vehicleCurrentOdometer
        : (_selectedVehicle?.currentOdometer ?? 0);
    final odoError = validateMonotonicOdometer(
      nextOdometer: parsedOdometer,
      minimumOdometer: minOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoError != null) {
      setState(() => _errorMessage = odoError.message);
      return;
    }

    final orderLoads = <DriverOrderLoadInput>[];
    for (final order in orders) {
      final draft = _drafts[order.cateringOrderId]!;
      final parsedCount = int.tryParse(draft.countController.text.trim());
      if (parsedCount == null) {
        setState(
          () => _errorMessage =
              'Enter an integer container count for ${order.clientName}.',
        );
        return;
      }
      final expected = (order.packedContainerCount ?? 1) >= 1
          ? (order.packedContainerCount ?? 1)
          : 1;
      final loadInput = DriverOrderLoadInput(
        cateringOrderId: order.cateringOrderId,
        actualContainerCount: parsedCount,
        varianceType: parsedCount == expected
            ? null
            : _effectiveUiVarianceType(
                draft: draft,
                actualCount: parsedCount,
                expectedCount: expected,
              ),
        varianceReason:
            parsedCount == expected ? null : draft.reasonController.text.trim(),
      );
      final loadError = validateDriverOrderLoad(
        load: loadInput,
        expectedContainerCount: expected,
      );
      if (loadError != null) {
        setState(() => _errorMessage = loadError.message);
        return;
      }
      orderLoads.add(loadInput);
    }

    final conditionCheck = _conditionPassed
        ? const TripConditionCheckInput.passed()
        : TripConditionCheckInput.issue(
            severity: _severity,
            description: _issueDescriptionController.text.trim(),
            photoMediaId: _attachedPhoto?.id,
          );
    final checkError = validateTripConditionCheck(conditionCheck);
    if (checkError != null) {
      setState(() => _errorMessage = checkError.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (_isAssigned) {
        final request = StartAssignedTripRequest(
          orderLoads: orderLoads,
          startOdometer: parsedOdometer,
          conditionCheck: conditionCheck,
        );
        if (queue != null) {
          result = await queue.executeOrQueue<Trip>(
            operationType: OfflineMutationOperationType.startAssignedTrip,
            endpoint: 'POST ${tripStartPath(widget.assignedTrip!.id)}',
            payload: <String, Object?>{
              'tripId': widget.assignedTrip!.id,
              'request': request.toJson(),
            },
            summary: 'Start assigned Trip ($parsedOdometer km)',
            execute: (idempotencyKey) => widget.transport.startAssignedTrip(
              accessToken: widget.accessToken,
              tripId: widget.assignedTrip!.id,
              request: request,
              idempotencyKey: idempotencyKey,
            ),
          );
        } else {
          final started = await widget.transport.startAssignedTrip(
            accessToken: widget.accessToken,
            tripId: widget.assignedTrip!.id,
            request: request,
          );
          result = OfflineMutationResult<Trip>.synced(started);
        }
      } else {
        final vehicle = _selectedVehicle;
        if (vehicle == null) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = 'Select an available parked Vehicle.';
          });
          return;
        }
        // Group selected orders by delivery address into 1..N Trip Stops.
        final grouped =
            <String, ({String label, String address, List<String> ids})>{};
        for (final order in orders) {
          final address = (order.deliveryAddress?.trim().isNotEmpty ?? false)
              ? order.deliveryAddress!.trim()
              : order.clientName;
          final key = address.toLowerCase();
          final bucket = grouped.putIfAbsent(
            key,
            () => (label: order.clientName, address: address, ids: <String>[]),
          );
          bucket.ids.add(order.cateringOrderId);
        }
        final stops = grouped.values
            .map(
              (b) => TripStopInput(
                destinationLabel: b.label,
                address: b.address,
                cateringOrderIds: b.ids,
              ),
            )
            .toList(growable: false);

        final request = StartDeliveryTripRequest(
          vehicleId: vehicle.id,
          stops: stops,
          orderLoads: orderLoads,
          startOdometer: parsedOdometer,
          conditionCheck: conditionCheck,
        );
        if (queue != null) {
          result = await queue.executeOrQueue<Trip>(
            operationType: OfflineMutationOperationType.startDeliveryTrip,
            endpoint: 'POST $tripDeliveryPath',
            payload: <String, Object?>{'request': request.toJson()},
            summary: 'Start Delivery Trip on ${vehicle.name} '
                '($parsedOdometer km)',
            execute: (idempotencyKey) => widget.transport.startDeliveryTrip(
              accessToken: widget.accessToken,
              request: request,
              idempotencyKey: idempotencyKey,
            ),
          );
        } else {
          final started = await widget.transport.startDeliveryTrip(
            accessToken: widget.accessToken,
            request: request,
          );
          result = OfflineMutationResult<Trip>.synced(started);
        }
      }

      if (!mounted) return;
      if (result.isQueued) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Saved offline — queued for sync.')),
        );
        Navigator.of(context).pop((trip: null, lockedOutMessage: null));
        return;
      }
      Navigator.of(context).pop((trip: result.value, lockedOutMessage: null));
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.error.code == ApiErrorCodes.vehicleUnsafeLockout) {
        Navigator.of(context).pop(
          (trip: null, lockedOutMessage: error.error.message),
        );
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = error.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final orders = _ordersToLoad;

    return AlertDialog(
      title: Text(
        _isAssigned ? 'Load & Depart Assigned Trip' : 'Start Delivery Trip',
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorMessage != null) ...<Widget>[
                buildTripDialogErrorBanner(theme, _errorMessage!),
                const SizedBox(height: 12),
              ],
              if (!_isAssigned) ...<Widget>[
                DropdownButtonFormField<String>(
                  key: const Key('self_start_vehicle_dropdown'),
                  initialValue: _selectedVehicleId,
                  decoration: const InputDecoration(
                    labelText: 'Vehicle',
                    border: OutlineInputBorder(),
                  ),
                  items: widget.availableVehicles
                      .map(
                        (v) => DropdownMenuItem<String>(
                          value: v.id,
                          child: Text(
                            '${v.name} (${v.licensePlate}) — '
                            '${v.currentOdometer} km',
                          ),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: _isSubmitting
                      ? null
                      : (value) {
                          setState(() {
                            _selectedVehicleId = value;
                            final v = _selectedVehicle;
                            if (v != null) {
                              _odometerController.text =
                                  v.currentOdometer.toString();
                            }
                          });
                        },
                ),
                const SizedBox(height: 14),
                Text(
                  'Select Ready Delivery Orders',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                ...widget.readyOrders.map(
                  (order) => CheckboxListTile(
                    key:
                        Key('self_start_select_order_${order.cateringOrderId}'),
                    contentPadding: EdgeInsets.zero,
                    value:
                        _selectedReadyOrderIds.contains(order.cateringOrderId),
                    onChanged:
                        _isSubmitting ? null : (_) => _toggleReadyOrder(order),
                    title: Text(order.clientName),
                    subtitle: Text(
                      '${formatOrderContainerSummary(order)} • '
                      '${order.deliveryAddress ?? 'No address'}',
                    ),
                  ),
                ),
                const Divider(height: 24),
              ],
              if (orders.isNotEmpty) ...<Widget>[
                Text(
                  'Confirm Loaded Containers',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                ...orders.map((order) => _buildOrderLoadCard(theme, order)),
                const Divider(height: 24),
              ],
              TextField(
                key: const Key('load_start_odometer_field'),
                controller: _odometerController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Start Odometer (km)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TripConditionCheckSection(
                title: 'Pre-Trip Vehicle Condition Check',
                keyPrefix: 'delivery_start',
                conditionPassed: _conditionPassed,
                severity: _severity,
                descriptionController: _issueDescriptionController,
                attachedPhoto: _attachedPhoto,
                isUploadingPhoto: _isUploadingPhoto,
                uploadProgress: _photoUploadProgress,
                photoErrorMessage: _photoErrorMessage,
                onRetryPhotoUpload: _lastFailedPhotoUpload == null
                    ? null
                    : () => _uploadSelectedPhoto(_lastFailedPhotoUpload!),
                isDisabled: _isSubmitting,
                onPassedChanged: (passed) =>
                    setState(() => _conditionPassed = passed),
                onSeverityChanged: (value) => setState(() => _severity = value),
                onAttachPhoto: _attachPhoto,
                onRemovePhoto: () => setState(() => _attachedPhoto = null),
              ),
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
          key: const Key('load_depart_submit_button'),
          onPressed: _isSubmitting ? null : _submit,
          child:
              Text(_isSubmitting ? 'Departing...' : 'Confirm Loaded & Depart'),
        ),
      ],
    );
  }

  VarianceType _effectiveUiVarianceType({
    required _OrderLoadDraft draft,
    required int actualCount,
    required int expectedCount,
  }) {
    return draft.varianceType ??
        (actualCount < expectedCount
            ? VarianceType.shorted
            : VarianceType.substituted);
  }

  Widget _buildOrderLoadCard(ThemeData theme, TripStopOrderSummary order) {
    final draft = _drafts.putIfAbsent(
      order.cateringOrderId,
      () => _OrderLoadDraft(initialCount: order.packedContainerCount ?? 1),
    );
    final expected = (order.packedContainerCount ?? 1) >= 1
        ? (order.packedContainerCount ?? 1)
        : 1;
    final parsedActual = int.tryParse(draft.countController.text.trim());
    final isMismatch =
        parsedActual != null && parsedActual >= 1 && parsedActual != expected;
    final effectiveType = _effectiveUiVarianceType(
      draft: draft,
      actualCount: parsedActual ?? expected,
      expectedCount: expected,
    );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(order.clientName, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Expected: ${formatOrderContainerSummary(order)}',
              style: theme.textTheme.bodySmall,
            ),
            if (order.dietaryFlags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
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
            const SizedBox(height: 10),
            TextField(
              key: Key('load_count_field_${order.cateringOrderId}'),
              controller: draft.countController,
              enabled: !_isSubmitting,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Actual Loaded Containers',
                border: OutlineInputBorder(),
              ),
            ),
            if (isMismatch) ...<Widget>[
              const SizedBox(height: 10),
              DropdownButtonFormField<VarianceType>(
                key: Key('load_variance_type_${order.cateringOrderId}'),
                initialValue: effectiveType,
                decoration: const InputDecoration(
                  labelText: 'Container Count Variance Type',
                  border: OutlineInputBorder(),
                ),
                items: VarianceType.values
                    .map(
                      (t) => DropdownMenuItem<VarianceType>(
                        value: t,
                        child: Text(t.displayName),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _isSubmitting
                    ? null
                    : (value) => setState(() => draft.varianceType = value),
              ),
              const SizedBox(height: 10),
              TextField(
                key: Key('load_variance_reason_${order.cateringOrderId}'),
                controller: draft.reasonController,
                enabled: !_isSubmitting,
                decoration: const InputDecoration(
                  labelText: 'Variance Reason (Required)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Dialog for recording arrival at a **Trip Stop** with monotonic `km`
/// odometer and optional non-blocking GPS capture.
class ArriveTripStopDialog extends StatefulWidget {
  const ArriveTripStopDialog({
    required this.transport,
    required this.accessToken,
    required this.trip,
    required this.stop,
    this.gpsProvider,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Trip trip;
  final TripStop stop;
  final DriverGpsProvider? gpsProvider;

  @override
  State<ArriveTripStopDialog> createState() => _ArriveTripStopDialogState();
}

class _ArriveTripStopDialogState extends State<ArriveTripStopDialog> {
  late final TextEditingController _odometerController;
  DriverGpsCoordinates? _capturedGps;
  String? _gpsStatus;
  bool _isCapturingGps = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final minOdo =
        widget.trip.lastRecordedOdometer ?? widget.trip.vehicleCurrentOdometer;
    _odometerController = TextEditingController(text: minOdo.toString());
  }

  @override
  void dispose() {
    _odometerController.dispose();
    super.dispose();
  }

  Future<void> _captureGps() async {
    setState(() {
      _isCapturingGps = true;
      _gpsStatus = null;
    });
    try {
      final coords =
          widget.gpsProvider == null ? null : await widget.gpsProvider!();
      if (!mounted) return;
      setState(() {
        _capturedGps = coords;
        _isCapturingGps = false;
        _gpsStatus = coords == null
            ? 'GPS unavailable (optional — you can still continue).'
            : 'GPS captured (${coords.lat.toStringAsFixed(4)}, '
                '${coords.lng.toStringAsFixed(4)})';
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isCapturingGps = false;
        _gpsStatus = 'GPS unavailable (optional — you can still continue).';
      });
    }
  }

  Future<void> _submit() async {
    final parsedOdo = int.tryParse(_odometerController.text.trim());
    if (parsedOdo == null) {
      setState(
        () => _errorMessage = 'Enter a valid integer arrival odometer in km.',
      );
      return;
    }
    final minOdo =
        widget.trip.lastRecordedOdometer ?? widget.trip.vehicleCurrentOdometer;
    final odoError = validateMonotonicOdometer(
      nextOdometer: parsedOdo,
      minimumOdometer: minOdo,
      fieldLabel: 'Arrival odometer',
    );
    if (odoError != null) {
      setState(() => _errorMessage = odoError.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final request = UpdateTripStopRequest(
        stage: TripStopStage.arrived,
        arrivalOdometer: parsedOdo,
        gpsLat: _capturedGps?.lat,
        gpsLng: _capturedGps?.lng,
      );
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (queue != null) {
        result = await queue.executeOrQueue<Trip>(
          operationType: OfflineMutationOperationType.updateTripStop,
          endpoint: 'PATCH ${tripStopPath(widget.trip.id, widget.stop.id)}',
          payload: <String, Object?>{
            'tripId': widget.trip.id,
            'stopId': widget.stop.id,
            'request': request.toJson(),
          },
          summary: 'Arrive at ${widget.stop.destinationLabel} ($parsedOdo km)',
          execute: (idempotencyKey) => widget.transport.updateTripStop(
            accessToken: widget.accessToken,
            tripId: widget.trip.id,
            stopId: widget.stop.id,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.updateTripStop(
          accessToken: widget.accessToken,
          tripId: widget.trip.id,
          stopId: widget.stop.id,
          request: request,
        );
        result = OfflineMutationResult<Trip>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Arrival saved offline — queued for sync.'),
          ),
        );
        Navigator.of(context).pop();
        return;
      }
      Navigator.of(context).pop(result.value);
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
      title: Text('Arrived at ${widget.stop.destinationLabel}'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(widget.stop.address, style: theme.textTheme.bodyMedium),
            if (_errorMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              buildTripDialogErrorBanner(theme, _errorMessage!),
            ],
            const SizedBox(height: 14),
            TextField(
              key: const Key('stop_arrival_odometer_field'),
              controller: _odometerController,
              enabled: !_isSubmitting,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Arrival Odometer (km)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('stop_arrive_gps_button'),
              onPressed: _isSubmitting || _isCapturingGps ? null : _captureGps,
              icon: const Icon(Icons.my_location_outlined),
              label: Text(
                _isCapturingGps ? 'Capturing GPS...' : 'Capture GPS (Optional)',
              ),
            ),
            if (_gpsStatus != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(_gpsStatus!, style: theme.textTheme.bodySmall),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('stop_arrive_submit_button'),
          onPressed: _isSubmitting ? null : _submit,
          child: Text(_isSubmitting ? 'Saving...' : 'Confirm Arrival'),
        ),
      ],
    );
  }
}

/// Dialog for completing an `arrived` **Trip Stop** with optional recipient
/// note, optional single delivery photo, and optional non-blocking GPS.
class CompleteTripStopDialog extends StatefulWidget {
  const CompleteTripStopDialog({
    required this.transport,
    required this.accessToken,
    required this.trip,
    required this.stop,
    this.gpsProvider,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Trip trip;
  final TripStop stop;
  final DriverGpsProvider? gpsProvider;

  @override
  State<CompleteTripStopDialog> createState() => _CompleteTripStopDialogState();
}

class _CompleteTripStopDialogState extends State<CompleteTripStopDialog> {
  final TextEditingController _noteController = TextEditingController();
  MediaObjectSummary? _deliveryPhoto;
  MediaUploadRequest? _lastFailedPhotoUpload;
  DriverGpsCoordinates? _capturedGps;
  String? _gpsStatus;
  bool _isUploadingPhoto = false;
  double? _photoUploadProgress;
  String? _photoErrorMessage;
  bool _isCapturingGps = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _uploadSelectedPhoto(MediaUploadRequest selected) async {
    final compressor = MediaPipelineScope.compressorOf(context);
    setState(() {
      _isUploadingPhoto = true;
      _photoUploadProgress = null;
      _photoErrorMessage = null;
      _errorMessage = null;
    });
    try {
      final uploaded = await widget.transport.uploadMedia(
        token: widget.accessToken,
        request: selected,
        compressImage: compressor,
        onProgress: (fraction) {
          if (!mounted) return;
          setState(() => _photoUploadProgress = fraction);
        },
      );
      if (!mounted) return;
      setState(() {
        _deliveryPhoto = uploaded;
        _lastFailedPhotoUpload = null;
        _isUploadingPhoto = false;
        _photoUploadProgress = null;
        _photoErrorMessage = null;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _isUploadingPhoto = false;
        _photoUploadProgress = null;
        _lastFailedPhotoUpload = selected;
        _photoErrorMessage = formatMediaUploadError(
          error,
          fallback:
              'Unable to upload delivery photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _attachPhoto() async {
    try {
      final selected = await MediaPipelineScope.pickMedia(
        context,
        kind: MediaPickKind.image,
      );
      if (selected == null || !mounted) return;
      await _uploadSelectedPhoto(selected);
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _lastFailedPhotoUpload = null;
        _photoErrorMessage = formatMediaUploadError(
          error,
          fallback:
              'Unable to select delivery photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _captureGps() async {
    setState(() {
      _isCapturingGps = true;
      _gpsStatus = null;
    });
    try {
      final coords =
          widget.gpsProvider == null ? null : await widget.gpsProvider!();
      if (!mounted) return;
      setState(() {
        _capturedGps = coords;
        _isCapturingGps = false;
        _gpsStatus = coords == null
            ? 'GPS unavailable (optional — you can still complete).'
            : 'GPS captured (${coords.lat.toStringAsFixed(4)}, '
                '${coords.lng.toStringAsFixed(4)})';
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isCapturingGps = false;
        _gpsStatus = 'GPS unavailable (optional — you can still complete).';
      });
    }
  }

  Future<void> _submit() async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final trimmedNote = _noteController.text.trim();
      final request = UpdateTripStopRequest(
        stage: TripStopStage.completed,
        deliveryNote: trimmedNote.isEmpty ? null : trimmedNote,
        deliveryPhotoMediaId: _deliveryPhoto?.id,
        gpsLat: _capturedGps?.lat,
        gpsLng: _capturedGps?.lng,
      );
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (queue != null) {
        result = await queue.executeOrQueue<Trip>(
          operationType: OfflineMutationOperationType.updateTripStop,
          endpoint: 'PATCH ${tripStopPath(widget.trip.id, widget.stop.id)}',
          payload: <String, Object?>{
            'tripId': widget.trip.id,
            'stopId': widget.stop.id,
            'request': request.toJson(),
          },
          summary: 'Complete stop ${widget.stop.destinationLabel}',
          execute: (idempotencyKey) => widget.transport.updateTripStop(
            accessToken: widget.accessToken,
            tripId: widget.trip.id,
            stopId: widget.stop.id,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.updateTripStop(
          accessToken: widget.accessToken,
          tripId: widget.trip.id,
          stopId: widget.stop.id,
          request: request,
        );
        result = OfflineMutationResult<Trip>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Delivery completion saved offline — queued for sync.',
            ),
          ),
        );
        Navigator.of(context).pop();
        return;
      }
      Navigator.of(context).pop(result.value);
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
      title: Text('Complete ${widget.stop.destinationLabel}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                'Marks ${widget.stop.orders.length} attached Catering '
                'Order(s) as Delivered.',
                style: theme.textTheme.bodyMedium,
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                buildTripDialogErrorBanner(theme, _errorMessage!),
              ],
              const SizedBox(height: 14),
              TextField(
                key: const Key('stop_delivery_note_field'),
                controller: _noteController,
                enabled: !_isSubmitting,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Recipient / Delivery Note (Optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const Key('stop_delivery_photo_button'),
                    onPressed: _isSubmitting || _isUploadingPhoto
                        ? null
                        : _attachPhoto,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(
                      _isUploadingPhoto
                          ? 'Uploading Photo...'
                          : (_deliveryPhoto == null
                              ? 'Add Delivery Photo (Optional)'
                              : 'Replace Delivery Photo'),
                    ),
                  ),
                  if (_deliveryPhoto != null)
                    InputChip(
                      label: const Text('Delivery photo attached'),
                      onDeleted: _isSubmitting
                          ? null
                          : () => setState(() => _deliveryPhoto = null),
                    ),
                  OutlinedButton.icon(
                    key: const Key('stop_complete_gps_button'),
                    onPressed:
                        _isSubmitting || _isCapturingGps ? null : _captureGps,
                    icon: const Icon(Icons.my_location_outlined),
                    label: Text(
                      _isCapturingGps
                          ? 'Capturing GPS...'
                          : 'Capture GPS (Optional)',
                    ),
                  ),
                ],
              ),
              if (_isUploadingPhoto) ...<Widget>[
                const SizedBox(height: 8),
                MediaUploadProgressBar(
                  progress: _photoUploadProgress,
                  label: 'Uploading photo',
                  progressBarKey: const Key('stop_delivery_photo_progress_bar'),
                  statusTextKey: const Key('stop_delivery_photo_progress_text'),
                ),
              ],
              if (_photoErrorMessage != null) ...<Widget>[
                const SizedBox(height: 8),
                MediaUploadErrorBanner(
                  bannerKey: const Key('stop_delivery_photo_error'),
                  retryButtonKey: const Key('stop_delivery_photo_retry_button'),
                  message: _photoErrorMessage!,
                  onRetry: _isUploadingPhoto || _lastFailedPhotoUpload == null
                      ? null
                      : () => _uploadSelectedPhoto(_lastFailedPhotoUpload!),
                ),
              ],
              if (_gpsStatus != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(_gpsStatus!, style: theme.textTheme.bodySmall),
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
          key: const Key('stop_complete_submit_button'),
          onPressed: _isSubmitting ? null : _submit,
          child: Text(_isSubmitting ? 'Completing...' : 'Complete Stop'),
        ),
      ],
    );
  }
}
