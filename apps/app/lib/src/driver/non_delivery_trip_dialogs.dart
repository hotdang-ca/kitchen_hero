import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/media_upload_status_widgets.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared inline pre-/post-trip **Vehicle** condition check section with
/// Pass/Report Issue selection, severity, description, and optional photo
/// attachment.
class TripConditionCheckSection extends StatelessWidget {
  const TripConditionCheckSection({
    required this.title,
    required this.keyPrefix,
    required this.conditionPassed,
    required this.severity,
    required this.descriptionController,
    required this.attachedPhoto,
    required this.isUploadingPhoto,
    required this.isDisabled,
    required this.onPassedChanged,
    required this.onSeverityChanged,
    required this.onAttachPhoto,
    required this.onRemovePhoto,
    this.uploadProgress,
    this.photoErrorMessage,
    this.onRetryPhotoUpload,
    super.key,
  });

  final String title;
  final String keyPrefix;
  final bool conditionPassed;
  final ConditionReportSeverity severity;
  final TextEditingController descriptionController;
  final MediaObjectSummary? attachedPhoto;
  final bool isUploadingPhoto;
  final double? uploadProgress;
  final String? photoErrorMessage;
  final VoidCallback? onRetryPhotoUpload;
  final bool isDisabled;
  final ValueChanged<bool> onPassedChanged;
  final ValueChanged<ConditionReportSeverity> onSeverityChanged;
  final VoidCallback onAttachPhoto;
  final VoidCallback onRemovePhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(title, style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: <Widget>[
            ChoiceChip(
              key: Key('${keyPrefix}_check_pass_chip'),
              label: const Text('Pass — Vehicle OK'),
              selected: conditionPassed,
              onSelected: isDisabled ? null : (_) => onPassedChanged(true),
            ),
            ChoiceChip(
              key: Key('${keyPrefix}_check_issue_chip'),
              label: const Text('Report Issue'),
              selected: !conditionPassed,
              onSelected: isDisabled ? null : (_) => onPassedChanged(false),
            ),
          ],
        ),
        if (!conditionPassed) ...<Widget>[
          const SizedBox(height: 12),
          DropdownButtonFormField<ConditionReportSeverity>(
            key: Key('${keyPrefix}_issue_severity_dropdown'),
            initialValue: severity,
            decoration: const InputDecoration(
              labelText: 'Issue Severity',
              border: OutlineInputBorder(),
            ),
            items: ConditionReportSeverity.values
                .map(
                  (s) => DropdownMenuItem<ConditionReportSeverity>(
                    value: s,
                    child: Text(s.displayName),
                  ),
                )
                .toList(growable: false),
            onChanged: isDisabled
                ? null
                : (value) {
                    if (value != null) onSeverityChanged(value);
                  },
          ),
          const SizedBox(height: 12),
          TextField(
            key: Key('${keyPrefix}_issue_description_field'),
            controller: descriptionController,
            enabled: !isDisabled,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Issue Description',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              OutlinedButton.icon(
                key: Key('${keyPrefix}_attach_photo_button'),
                onPressed:
                    isDisabled || isUploadingPhoto ? null : onAttachPhoto,
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(
                  isUploadingPhoto
                      ? 'Uploading Photo...'
                      : (attachedPhoto == null
                          ? 'Attach Photo (Optional)'
                          : 'Replace Photo'),
                ),
              ),
              if (attachedPhoto != null)
                InputChip(
                  label: Text(
                    'Photo attached (${attachedPhoto!.contentType.wireValue})',
                  ),
                  onDeleted: isDisabled ? null : onRemovePhoto,
                ),
            ],
          ),
          if (isUploadingPhoto) ...<Widget>[
            const SizedBox(height: 8),
            MediaUploadProgressBar(
              progress: uploadProgress,
              label: 'Uploading photo',
              progressBarKey: Key('${keyPrefix}_photo_progress_bar'),
              statusTextKey: Key('${keyPrefix}_photo_progress_text'),
            ),
          ],
          if (photoErrorMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            MediaUploadErrorBanner(
              bannerKey: Key('${keyPrefix}_photo_error'),
              retryButtonKey: Key('${keyPrefix}_photo_retry_button'),
              message: photoErrorMessage!,
              onRetry: isUploadingPhoto ? null : onRetryPhotoUpload,
            ),
          ],
        ],
      ],
    );
  }
}

Widget buildTripDialogErrorBanner(ThemeData theme, String message) {
  return Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: theme.colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      message,
      style: TextStyle(color: theme.colorScheme.onErrorContainer),
    ),
  );
}

/// Dialog for a **Driver** to start an authorized non-delivery **Trip**
/// (`supply_run`, `vehicle_maintenance`, or `other_authorized`) with a
/// mandatory pre-trip **Vehicle** condition check (with optional photo) and
/// monotonic `km` odometer.
class StartNonDeliveryTripDialog extends StatefulWidget {
  const StartNonDeliveryTripDialog({
    required this.transport,
    required this.accessToken,
    required this.availableVehicles,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final List<Vehicle> availableVehicles;

  @override
  State<StartNonDeliveryTripDialog> createState() =>
      _StartNonDeliveryTripDialogState();
}

class _StartNonDeliveryTripDialogState
    extends State<StartNonDeliveryTripDialog> {
  String? _selectedVehicleId;
  TripPurpose _purpose = TripPurpose.supplyRun;
  final TextEditingController _purposeNoteController = TextEditingController();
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

  Vehicle? get _selectedVehicle {
    for (final v in widget.availableVehicles) {
      if (v.id == _selectedVehicleId) return v;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.availableVehicles.isNotEmpty) {
      final first = widget.availableVehicles.first;
      _selectedVehicleId = first.id;
      _odometerController.text = first.currentOdometer.toString();
    }
  }

  @override
  void dispose() {
    _purposeNoteController.dispose();
    _odometerController.dispose();
    _issueDescriptionController.dispose();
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
    final vehicle = _selectedVehicle;
    if (vehicle == null) {
      setState(() => _errorMessage = 'Select an available parked Vehicle.');
      return;
    }

    final parsedOdometer = int.tryParse(_odometerController.text.trim());
    if (parsedOdometer == null) {
      setState(
        () => _errorMessage = 'Enter a valid integer odometer reading in km.',
      );
      return;
    }

    final odoErr = validateMonotonicOdometer(
      nextOdometer: parsedOdometer,
      minimumOdometer: vehicle.currentOdometer,
      fieldLabel: 'Start odometer',
    );
    if (odoErr != null) {
      setState(() => _errorMessage = odoErr.message);
      return;
    }

    final conditionCheck = _conditionPassed
        ? const TripConditionCheckInput.passed()
        : TripConditionCheckInput.issue(
            severity: _severity,
            description: _issueDescriptionController.text.trim(),
            photoMediaId: _attachedPhoto?.id,
          );
    final request = StartNonDeliveryTripRequest(
      vehicleId: vehicle.id,
      purpose: _purpose,
      purposeNote: _purposeNoteController.text.trim(),
      startOdometer: parsedOdometer,
      conditionCheck: conditionCheck,
    );
    final reqErr = validateStartNonDeliveryTripRequest(request);
    if (reqErr != null) {
      setState(() => _errorMessage = reqErr.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (queue != null) {
        result = await queue.executeOrQueue<Trip>(
          operationType: OfflineMutationOperationType.startNonDeliveryTrip,
          endpoint: 'POST $tripNonDeliveryPath',
          payload: <String, Object?>{'request': request.toJson()},
          summary: 'Start ${request.purpose.displayName} Trip '
              '(${request.startOdometer} km)',
          execute: (idempotencyKey) => widget.transport.startNonDeliveryTrip(
            accessToken: widget.accessToken,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final started = await widget.transport.startNonDeliveryTrip(
          accessToken: widget.accessToken,
          request: request,
        );
        result = OfflineMutationResult<Trip>.synced(started);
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
    final selectedVehicle = _selectedVehicle;

    return AlertDialog(
      title: const Text('Start Non-Delivery Trip'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorMessage != null) ...<Widget>[
                buildTripDialogErrorBanner(theme, _errorMessage!),
                const SizedBox(height: 12),
              ],
              DropdownButtonFormField<String>(
                key: const Key('non_delivery_vehicle_dropdown'),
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
                          final next = _selectedVehicle;
                          if (next != null) {
                            _odometerController.text =
                                next.currentOdometer.toString();
                          }
                        });
                      },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<TripPurpose>(
                key: const Key('non_delivery_purpose_dropdown'),
                initialValue: _purpose,
                decoration: const InputDecoration(
                  labelText: 'Trip Purpose',
                  border: OutlineInputBorder(),
                ),
                items: const <TripPurpose>[
                  TripPurpose.supplyRun,
                  TripPurpose.vehicleMaintenance,
                  TripPurpose.otherAuthorized,
                ]
                    .map(
                      (p) => DropdownMenuItem<TripPurpose>(
                        value: p,
                        child: Text(p.displayName),
                      ),
                    )
                    .toList(growable: false),
                onChanged: _isSubmitting
                    ? null
                    : (value) {
                        if (value != null) setState(() => _purpose = value);
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('non_delivery_purpose_note_field'),
                controller: _purposeNoteController,
                enabled: !_isSubmitting,
                decoration: const InputDecoration(
                  labelText: 'Purpose / Approver Note (Required)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('non_delivery_start_odometer_field'),
                controller: _odometerController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Start Odometer (km)',
                  helperText: selectedVehicle == null
                      ? null
                      : 'Must be >= ${selectedVehicle.currentOdometer} km',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TripConditionCheckSection(
                title: 'Pre-Trip Vehicle Condition Check',
                keyPrefix: 'pre_trip',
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
                onSeverityChanged: (severity) =>
                    setState(() => _severity = severity),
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
          key: const Key('start_non_delivery_submit_button'),
          onPressed: _isSubmitting || _isUploadingPhoto ? null : _submit,
          child: const Text('Start Trip'),
        ),
      ],
    );
  }
}

/// Dialog for a **Driver** to park an active **Trip** with monotonic end
/// odometer (`km`) and mandatory post-trip **Vehicle** condition check (with
/// optional photo).
class ParkTripDialog extends StatefulWidget {
  const ParkTripDialog({
    required this.transport,
    required this.accessToken,
    required this.trip,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final Trip trip;

  @override
  State<ParkTripDialog> createState() => _ParkTripDialogState();
}

class _ParkTripDialogState extends State<ParkTripDialog> {
  late final TextEditingController _odometerController;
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

  int get _minimumOdometer =>
      widget.trip.lastRecordedOdometer ?? widget.trip.vehicleCurrentOdometer;

  @override
  void initState() {
    super.initState();
    _odometerController = TextEditingController(
      text: _minimumOdometer.toString(),
    );
  }

  @override
  void dispose() {
    _odometerController.dispose();
    _issueDescriptionController.dispose();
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
    final parsedOdometer = int.tryParse(_odometerController.text.trim());
    if (parsedOdometer == null) {
      setState(
        () => _errorMessage = 'Enter a valid integer odometer reading in km.',
      );
      return;
    }

    final odoErr = validateMonotonicOdometer(
      nextOdometer: parsedOdometer,
      minimumOdometer: _minimumOdometer,
      fieldLabel: 'End odometer',
    );
    if (odoErr != null) {
      setState(() => _errorMessage = odoErr.message);
      return;
    }

    final conditionCheck = _conditionPassed
        ? const TripConditionCheckInput.passed()
        : TripConditionCheckInput.issue(
            severity: _severity,
            description: _issueDescriptionController.text.trim(),
            photoMediaId: _attachedPhoto?.id,
          );
    final checkErr = validateTripConditionCheck(conditionCheck);
    if (checkErr != null) {
      setState(() => _errorMessage = checkErr.message);
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final request = ParkTripRequest(
        endOdometer: parsedOdometer,
        conditionCheck: conditionCheck,
      );
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final OfflineMutationResult<Trip> result;
      if (queue != null) {
        result = await queue.executeOrQueue<Trip>(
          operationType: OfflineMutationOperationType.parkTrip,
          endpoint: 'POST ${tripParkPath(widget.trip.id)}',
          payload: <String, Object?>{
            'tripId': widget.trip.id,
            'request': request.toJson(),
          },
          summary: 'Park ${widget.trip.vehicleName} ($parsedOdometer km)',
          execute: (idempotencyKey) => widget.transport.parkTrip(
            accessToken: widget.accessToken,
            tripId: widget.trip.id,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final parked = await widget.transport.parkTrip(
          accessToken: widget.accessToken,
          tripId: widget.trip.id,
          request: request,
        );
        result = OfflineMutationResult<Trip>.synced(parked);
      }
      if (!mounted) return;
      if (result.isQueued) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Park submission saved offline — queued for sync.'),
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
      title: const Text('Park Vehicle & Finish Trip'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorMessage != null) ...<Widget>[
                buildTripDialogErrorBanner(theme, _errorMessage!),
                const SizedBox(height: 12),
              ],
              Text(
                '${widget.trip.vehicleName} '
                '(${widget.trip.vehicleLicensePlate})',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('park_trip_end_odometer_field'),
                controller: _odometerController,
                enabled: !_isSubmitting,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'End Odometer (km)',
                  helperText: 'Must be >= $_minimumOdometer km',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TripConditionCheckSection(
                title: 'Post-Trip Vehicle Condition Check',
                keyPrefix: 'post_trip',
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
                onSeverityChanged: (severity) =>
                    setState(() => _severity = severity),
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
          key: const Key('park_trip_submit_button'),
          onPressed: _isSubmitting || _isUploadingPhoto ? null : _submit,
          child: const Text('Park Vehicle'),
        ),
      ],
    );
  }
}
