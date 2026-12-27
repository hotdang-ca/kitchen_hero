import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/media_upload_status_widgets.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared dialog for filing a standalone **Vehicle** **Condition Report** with
/// severity, description, and optional photo upload.
///
/// Used by both `ManagerFleetTab` and `DriverWorkspace`.
class ConditionReportFormDialog extends StatefulWidget {
  const ConditionReportFormDialog({
    required this.transport,
    required this.accessToken,
    required this.vehicles,
    this.initialVehicleId,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final List<Vehicle> vehicles;
  final String? initialVehicleId;

  @override
  State<ConditionReportFormDialog> createState() =>
      _ConditionReportFormDialogState();
}

class _ConditionReportFormDialogState extends State<ConditionReportFormDialog> {
  final TextEditingController _descriptionController = TextEditingController();

  late String? _selectedVehicleId;
  ConditionReportSeverity _severity = ConditionReportSeverity.minor;
  MediaObjectSummary? _attachedPhoto;
  MediaUploadRequest? _lastFailedPhotoUpload;
  bool _isUploadingPhoto = false;
  double? _photoUploadProgress;
  String? _photoErrorMessage;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final activeVehicles =
        widget.vehicles.where((v) => v.isActive).toList(growable: false);
    final candidates =
        activeVehicles.isNotEmpty ? activeVehicles : widget.vehicles;
    if (widget.initialVehicleId != null &&
        candidates.any((v) => v.id == widget.initialVehicleId)) {
      _selectedVehicleId = widget.initialVehicleId;
    } else if (candidates.isNotEmpty) {
      _selectedVehicleId = candidates.first.id;
    } else {
      _selectedVehicleId = null;
    }
  }

  @override
  void dispose() {
    _descriptionController.dispose();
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
    final vehicleId = _selectedVehicleId;
    if (vehicleId == null) {
      setState(() => _errorMessage = 'Select a Vehicle first.');
      return;
    }
    final description = _descriptionController.text.trim();
    if (description.isEmpty) {
      setState(() => _errorMessage = 'Please describe the issue.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final created = await widget.transport.createConditionReport(
        accessToken: widget.accessToken,
        request: CreateConditionReportRequest(
          assetId: vehicleId,
          severity: _severity,
          description: description,
          photoMediaId: _attachedPhoto?.id,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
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
    final activeVehicles =
        widget.vehicles.where((v) => v.isActive).toList(growable: false);
    final selectableVehicles =
        activeVehicles.isNotEmpty ? activeVehicles : widget.vehicles;

    return AlertDialog(
      title: const Text('Report Vehicle Issue'),
      content: SizedBox(
        width: 480,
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
              if (selectableVehicles.isEmpty)
                const Text('No active Vehicles are available to report on.')
              else ...<Widget>[
                DropdownButtonFormField<String>(
                  key: const Key('condition_report_vehicle_dropdown'),
                  isExpanded: true,
                  initialValue: _selectedVehicleId,
                  decoration: const InputDecoration(
                    labelText: 'Vehicle',
                    border: OutlineInputBorder(),
                  ),
                  items: selectableVehicles
                      .map(
                        (v) => DropdownMenuItem<String>(
                          value: v.id,
                          child: Text('${v.name} (${v.licensePlate})'),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: _isSubmitting
                      ? null
                      : (value) => setState(() => _selectedVehicleId = value),
                ),
                const SizedBox(height: 16),
                Text('Severity', style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: ConditionReportSeverity.values.map((severity) {
                    return ChoiceChip(
                      key: Key(
                        'condition_report_severity_${severity.wireValue}',
                      ),
                      label: Text(severity.displayName),
                      selected: _severity == severity,
                      onSelected: _isSubmitting
                          ? null
                          : (_) => setState(() => _severity = severity),
                    );
                  }).toList(growable: false),
                ),
                if (_severity ==
                    ConditionReportSeverity.unsafeDoNotUse) ...<Widget>[
                  const SizedBox(height: 8),
                  Text(
                    'Filing an Unsafe — Do Not Use report immediately locks '
                    'this Vehicle to Out of Service until a Manager or Admin '
                    'resolves it.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  key: const Key('condition_report_description_field'),
                  controller: _descriptionController,
                  maxLines: 3,
                  enabled: !_isSubmitting,
                  decoration: const InputDecoration(
                    labelText: 'Issue Description',
                    hintText: 'Describe the defect or safety concern',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: const Key('condition_report_attach_photo_button'),
                      onPressed: (_isSubmitting || _isUploadingPhoto)
                          ? null
                          : _attachPhoto,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(
                        _isUploadingPhoto
                            ? 'Uploading Photo...'
                            : _attachedPhoto == null
                                ? 'Attach Photo (Optional)'
                                : 'Replace Photo',
                      ),
                    ),
                    if (_attachedPhoto != null)
                      Chip(
                        label: Text(
                          'Photo attached '
                          '(${_attachedPhoto!.contentType.wireValue})',
                        ),
                        onDeleted: _isSubmitting
                            ? null
                            : () => setState(() => _attachedPhoto = null),
                      ),
                  ],
                ),
                if (_isUploadingPhoto) ...<Widget>[
                  const SizedBox(height: 8),
                  MediaUploadProgressBar(
                    progress: _photoUploadProgress,
                    label: 'Uploading photo',
                    progressBarKey:
                        const Key('condition_report_photo_progress_bar'),
                    statusTextKey:
                        const Key('condition_report_photo_progress_text'),
                  ),
                ],
                if (_photoErrorMessage != null) ...<Widget>[
                  const SizedBox(height: 8),
                  MediaUploadErrorBanner(
                    bannerKey: const Key('condition_report_photo_error'),
                    retryButtonKey:
                        const Key('condition_report_photo_retry_button'),
                    message: _photoErrorMessage!,
                    onRetry: _isUploadingPhoto || _lastFailedPhotoUpload == null
                        ? null
                        : () => _uploadSelectedPhoto(_lastFailedPhotoUpload!),
                  ),
                ],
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
          key: const Key('condition_report_submit_button'),
          onPressed:
              (_isSubmitting || selectableVehicles.isEmpty) ? null : _submit,
          child: Text(_isSubmitting ? 'Submitting...' : 'Submit Report'),
        ),
      ],
    );
  }
}
