import 'dart:typed_data';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Callback that selects or captures an image or PDF payload to upload through
/// the authorized media pipeline. Returning `null` indicates cancellation.
typedef MediaFilePicker = Future<MediaUploadRequest?> Function();

/// Minimal valid 1x1 PNG sample photo used by [defaultSampleMediaPicker] for
/// Sprint 0 end-to-end verification before device camera/file pickers arrive.
final Uint8List _defaultSamplePngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

/// Default sample media picker returning a valid PNG photo payload.
Future<MediaUploadRequest?> defaultSampleMediaPicker() async {
  return MediaUploadRequest(
    bytes: _defaultSamplePngBytes,
    contentType: MediaContentType.png,
  );
}

/// Shell-level scope exposing optional [mediaPicker] and client-side
/// [imageCompressor] hooks to descendant feature views.
class MediaPipelineScope extends InheritedWidget {
  const MediaPipelineScope({
    required super.child,
    this.mediaPicker,
    this.imageCompressor,
    super.key,
  });

  final MediaFilePicker? mediaPicker;
  final MediaImageCompressor? imageCompressor;

  static MediaPipelineScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<MediaPipelineScope>();
  }

  @override
  bool updateShouldNotify(covariant MediaPipelineScope oldWidget) {
    return oldWidget.mediaPicker != mediaPicker ||
        oldWidget.imageCompressor != imageCompressor;
  }
}

/// Reusable authorized media upload and preview card shared across individual
/// workspaces and PIN-verified Station workspaces.
class MediaUploadPreviewCard extends StatefulWidget {
  const MediaUploadPreviewCard({
    required this.transport,
    required this.authToken,
    this.actingStaffToken,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;

  @override
  State<MediaUploadPreviewCard> createState() => _MediaUploadPreviewCardState();
}

class _MediaUploadPreviewCardState extends State<MediaUploadPreviewCard> {
  MediaObjectSummary? _uploadedSummary;
  DownloadedMedia? _downloadedMedia;
  bool _isBusy = false;
  String? _errorMessage;

  @override
  void didUpdateWidget(covariant MediaUploadPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authToken != widget.authToken ||
        oldWidget.actingStaffToken != widget.actingStaffToken) {
      _uploadedSummary = null;
      _downloadedMedia = null;
      _errorMessage = null;
      _isBusy = false;
    }
  }

  Future<void> _runBusyAction(
    Future<void> Function() action, {
    required String fallbackError,
  }) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });

    try {
      await action();
      if (!mounted) return;
      setState(() => _isBusy = false);
    } on ApiException catch (error) {
      if (!mounted) return;
      final isOffline = error.error.code == ApiErrorCodes.networkError ||
          error.statusCode == 0;
      setState(() {
        _isBusy = false;
        _errorMessage = isOffline
            ? 'You are offline. Photo and PDF uploads require an active '
                'network connection.'
            : error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _errorMessage = fallbackError;
      });
    }
  }

  Future<void> _handleUpload() async {
    final scope = MediaPipelineScope.maybeOf(context);
    final picker = scope?.mediaPicker ?? defaultSampleMediaPicker;
    final compressor = scope?.imageCompressor;

    final selected = await picker();
    if (selected == null || !mounted) return;

    await _runBusyAction(
      () async {
        final summary = await widget.transport.uploadMedia(
          token: widget.authToken,
          actingStaffToken: widget.actingStaffToken,
          request: selected,
          compressImage: compressor,
        );
        final downloaded = await widget.transport.downloadMedia(
          token: widget.authToken,
          mediaId: summary.id,
        );
        if (!mounted) return;
        _uploadedSummary = summary;
        _downloadedMedia = downloaded;
      },
      fallbackError: 'Unable to upload media right now. Please try again.',
    );
  }

  Future<void> _handleReloadPreview() async {
    final summary = _uploadedSummary;
    if (summary == null) return;

    await _runBusyAction(
      () async {
        final downloaded = await widget.transport.downloadMedia(
          token: widget.authToken,
          mediaId: summary.id,
        );
        if (!mounted) return;
        _downloadedMedia = downloaded;
      },
      fallbackError: 'Unable to retrieve media preview right now.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _uploadedSummary;
    final downloaded = _downloadedMedia;

    return Card(
      key: const Key('media_upload_preview_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.cloud_upload_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Media Upload & Preview',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Upload a JPEG, PNG, WebP photo or PDF document and preview it '
              'through the authorized media pipeline.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  key: const Key('media_upload_button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(180, 56),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                  ),
                  onPressed: _isBusy ? null : _handleUpload,
                  icon: _isBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_a_photo_outlined),
                  label: Text(_isBusy ? 'Uploading...' : 'Upload Media'),
                ),
                if (summary != null)
                  OutlinedButton.icon(
                    key: const Key('media_reload_preview_button'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(140, 56),
                    ),
                    onPressed: _isBusy ? null : _handleReloadPreview,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reload Preview'),
                  ),
              ],
            ),
            if (_errorMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                key: const Key('media_upload_error'),
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _errorMessage!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
            if (summary != null && downloaded != null) ...<Widget>[
              const Divider(height: 28),
              Text(
                '${summary.contentType.displayName} • '
                '${summary.byteSize} bytes',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                'Download URL: ${summary.downloadUrl}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              if (downloaded.contentType.isImage)
                Container(
                  constraints: const BoxConstraints(
                    maxHeight: 200,
                    minHeight: 96,
                  ),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.memory(
                    downloaded.bytes,
                    key: const Key('media_preview_image'),
                    fit: BoxFit.contain,
                    errorBuilder: (context, _, __) => const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Image uploaded (preview unavailable).'),
                      ),
                    ),
                  ),
                )
              else
                Container(
                  key: const Key('media_preview_pdf'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.picture_as_pdf_outlined,
                        size: 32,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Authorized PDF Document ready '
                          '(${downloaded.bytes.length} bytes)',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
