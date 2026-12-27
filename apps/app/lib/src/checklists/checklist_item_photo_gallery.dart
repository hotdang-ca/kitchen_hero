import 'dart:async';

import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/media/media_upload_status_widgets.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Multi-photo (`1..N`, capped at [maxChecklistRunItemPhotos]) evidence gallery
/// embedded inside a Checklist Run item card when `photoRequirement` is
/// `optional` or `required`.
///
/// Reuses [MediaPipelineScope] (picker + client-side image compressor) and the
/// authorized media upload/download endpoints on [KitchenHeroTransport].
class ChecklistItemPhotoGallery extends StatefulWidget {
  const ChecklistItemPhotoGallery({
    required this.transport,
    required this.authToken,
    required this.runId,
    required this.item,
    required this.isLocked,
    required this.promptOnInteract,
    required this.onDetailUpdated,
    this.actingStaffToken,
    this.onInteractionBlocked,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final String runId;
  final ChecklistRunItem item;
  final bool isLocked;
  final bool promptOnInteract;
  final VoidCallback? onInteractionBlocked;
  final ValueChanged<ChecklistRunDetail> onDetailUpdated;

  @override
  State<ChecklistItemPhotoGallery> createState() =>
      _ChecklistItemPhotoGalleryState();
}

class _ChecklistItemPhotoGalleryState extends State<ChecklistItemPhotoGallery> {
  final Map<String, DownloadedMedia> _downloadedByMediaId =
      <String, DownloadedMedia>{};
  final Set<String> _loadingMediaIds = <String>{};
  bool _isUploading = false;
  double? _uploadProgress;
  MediaUploadRequest? _lastFailedUpload;
  final Set<String> _removingPhotoIds = <String>{};
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _syncThumbnails();
  }

  @override
  void didUpdateWidget(covariant ChecklistItemPhotoGallery oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authToken != widget.authToken ||
        oldWidget.transport != widget.transport) {
      _downloadedByMediaId.clear();
      _loadingMediaIds.clear();
    }
    _syncThumbnails();
  }

  void _syncThumbnails() {
    for (final photo in widget.item.photos) {
      if (!_downloadedByMediaId.containsKey(photo.mediaObjectId) &&
          !_loadingMediaIds.contains(photo.mediaObjectId)) {
        unawaited(_downloadThumbnail(photo.mediaObjectId));
      }
    }
  }

  Future<void> _downloadThumbnail(String mediaObjectId) async {
    _loadingMediaIds.add(mediaObjectId);
    try {
      final downloaded = await widget.transport.downloadMedia(
        token: widget.authToken,
        mediaId: mediaObjectId,
      );
      if (!mounted) return;
      setState(() {
        _downloadedByMediaId[mediaObjectId] = downloaded;
        _loadingMediaIds.remove(mediaObjectId);
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _loadingMediaIds.remove(mediaObjectId);
      });
    }
  }

  Future<void> _uploadSelectedPhoto(MediaUploadRequest selected) async {
    final compressor = MediaPipelineScope.compressorOf(context);
    setState(() {
      _isUploading = true;
      _uploadProgress = null;
      _errorMessage = null;
    });

    try {
      final uploaded = await widget.transport.uploadMedia(
        token: widget.authToken,
        actingStaffToken: widget.actingStaffToken,
        request: selected,
        compressImage: compressor,
        onProgress: (fraction) {
          if (!mounted) return;
          setState(() => _uploadProgress = fraction);
        },
      );
      final updatedDetail = await widget.transport.attachChecklistRunItemPhoto(
        token: widget.authToken,
        actingStaffToken: widget.actingStaffToken,
        runId: widget.runId,
        itemId: widget.item.id,
        request: AttachChecklistRunItemPhotoRequest(mediaObjectId: uploaded.id),
      );
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadProgress = null;
        _lastFailedUpload = null;
        _errorMessage = null;
      });
      widget.onDetailUpdated(updatedDetail);
      unawaited(_downloadThumbnail(uploaded.id));
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _uploadProgress = null;
        _lastFailedUpload = selected;
        _errorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to attach photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _handleAddPhoto() async {
    if (widget.isLocked) return;
    if (widget.promptOnInteract) {
      widget.onInteractionBlocked?.call();
      return;
    }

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
        _lastFailedUpload = null;
        _errorMessage = formatMediaUploadError(
          error,
          fallback: 'Unable to select photo right now. Please try again.',
        );
      });
    }
  }

  Future<void> _handleRemovePhoto(ChecklistRunItemPhoto photo) async {
    if (widget.isLocked) return;
    if (widget.promptOnInteract) {
      widget.onInteractionBlocked?.call();
      return;
    }

    setState(() {
      _removingPhotoIds.add(photo.id);
      _errorMessage = null;
    });

    try {
      final updatedDetail = await widget.transport.removeChecklistRunItemPhoto(
        token: widget.authToken,
        actingStaffToken: widget.actingStaffToken,
        runId: widget.runId,
        itemId: widget.item.id,
        photoId: photo.id,
      );
      if (!mounted) return;
      setState(() {
        _removingPhotoIds.remove(photo.id);
        _errorMessage = null;
      });
      widget.onDetailUpdated(updatedDetail);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _removingPhotoIds.remove(photo.id);
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _removingPhotoIds.remove(photo.id);
        _errorMessage = 'Unable to remove photo right now. Please try again.';
      });
    }
  }

  Future<void> _openFullPreview(
    ChecklistRunItemPhoto photo,
    DownloadedMedia downloaded,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final stationPart = photo.attachedAtStationName != null
            ? ' at ${photo.attachedAtStationName}'
            : '';
        return AlertDialog(
          title: Text('Photo — ${widget.item.label}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(
                      downloaded.bytes,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Attached by ${photo.attachedByStaffMemberName}$stationPart',
                  style: Theme.of(dialogContext).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final photos = widget.item.photos;
    final atLimit = photos.length >= maxChecklistRunItemPhotos;
    final isRequiredMissing =
        widget.item.photoRequirement == ChecklistPhotoRequirement.required &&
            photos.isEmpty &&
            widget.item.state != ChecklistRunItemState.notApplicable;

    return Container(
      key: Key('item_photo_gallery_${widget.item.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isRequiredMissing
              ? theme.colorScheme.outline
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.photo_library_outlined,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Photos (${photos.length} / $maxChecklistRunItemPhotos)',
                    key: Key('item_photo_count_${widget.item.id}'),
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
              if (!widget.isLocked)
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    key: Key('item_add_photo_button_${widget.item.id}'),
                    onPressed:
                        (_isUploading || atLimit) ? null : _handleAddPhoto,
                    icon: _isUploading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add_a_photo_outlined),
                    label: Text(
                      _isUploading
                          ? 'Uploading...'
                          : (atLimit ? 'Max 10 Photos' : 'Add Photo'),
                    ),
                  ),
                ),
            ],
          ),
          if (isRequiredMissing) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'At least 1 photo is required before completing this item '
              '(or mark N/A with a reason).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (_isUploading) ...<Widget>[
            const SizedBox(height: 10),
            MediaUploadProgressBar(
              progress: _uploadProgress,
              label: 'Uploading photo',
              progressBarKey: Key('item_photo_progress_bar_${widget.item.id}'),
              statusTextKey: Key('item_photo_progress_text_${widget.item.id}'),
            ),
          ],
          if (_errorMessage != null) ...<Widget>[
            const SizedBox(height: 10),
            MediaUploadErrorBanner(
              bannerKey: Key('item_photo_error_${widget.item.id}'),
              retryButtonKey: Key('item_photo_retry_button_${widget.item.id}'),
              message: _errorMessage!,
              onRetry: _isUploading || _lastFailedUpload == null
                  ? null
                  : () => _uploadSelectedPhoto(_lastFailedUpload!),
            ),
          ],
          if (photos.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: photos.map((photo) {
                final downloaded = _downloadedByMediaId[photo.mediaObjectId];
                final isRemoving = _removingPhotoIds.contains(photo.id);
                return SizedBox(
                  width: 152,
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        InkWell(
                          onTap: downloaded == null
                              ? null
                              : () => _openFullPreview(photo, downloaded),
                          child: Container(
                            height: 92,
                            color: theme.colorScheme.surfaceContainerHighest,
                            child: downloaded != null
                                ? Image.memory(
                                    downloaded.bytes,
                                    key: Key(
                                      'item_photo_thumbnail_${photo.id}',
                                    ),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Center(
                                      child: Icon(Icons.broken_image_outlined),
                                    ),
                                  )
                                : const Center(
                                    child: SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  photo.attachedByStaffMemberName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall,
                                ),
                              ),
                              if (!widget.isLocked)
                                IconButton(
                                  key: Key(
                                    'item_photo_remove_button_${photo.id}',
                                  ),
                                  tooltip: 'Remove photo',
                                  iconSize: 20,
                                  constraints: const BoxConstraints(
                                    minWidth: 56,
                                    minHeight: 56,
                                  ),
                                  onPressed: isRemoving
                                      ? null
                                      : () => _handleRemovePhoto(photo),
                                  icon: isRemoving
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(growable: false),
            ),
          ],
        ],
      ),
    );
  }
}
