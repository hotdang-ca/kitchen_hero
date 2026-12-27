import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Media selection kind requested by an operational UI surface.
enum MediaPickKind {
  /// Photo capture or image file selection (JPEG, PNG, WebP).
  image,

  /// PDF document selection (e.g. external Catering Order invoice PDF).
  pdf,

  /// Either an image or a PDF document.
  any,
}

/// Raw bytes and optional metadata returned by a platform image or file picker.
@immutable
class PickedRawFile {
  const PickedRawFile({
    required this.bytes,
    this.fileName,
    this.mimeType,
  });

  final Uint8List bytes;
  final String? fileName;
  final String? mimeType;
}

/// Injectable callback wrapping `image_picker` for camera/gallery capture.
typedef ImageSourcePickerFn = Future<PickedRawFile?> Function(
  ImageSource source,
);

/// Injectable callback wrapping `file_picker` for extension-filtered file
/// picks.
typedef FileExtensionsPickerFn = Future<PickedRawFile?> Function(
  List<String> allowedExtensions,
);

/// Cross-platform media picker interface exposed via `MediaPipelineScope`.
// ignore: one_member_abstracts
abstract interface class MediaPickerAdapter {
  Future<MediaUploadRequest?> pickMedia({
    required BuildContext context,
    required MediaPickKind kind,
  });
}

/// Detects an allowed [MediaContentType] from MIME type, magic bytes, or file
/// extension. Returns `null` if the payload is not a supported image or PDF.
MediaContentType? resolveMediaContentType({
  required Uint8List bytes,
  String? mimeType,
  String? fileName,
}) {
  final fromMime = MediaContentType.tryFromWireValue(mimeType);
  if (fromMime != null) {
    return fromMime;
  }

  // Magic-byte signature detection.
  if (bytes.length >= 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2D) {
    return MediaContentType.pdf;
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return MediaContentType.png;
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return MediaContentType.jpeg;
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return MediaContentType.webp;
  }

  // File extension fallback.
  final normalizedName = fileName?.trim().toLowerCase();
  if (normalizedName != null) {
    if (normalizedName.endsWith('.jpg') || normalizedName.endsWith('.jpeg')) {
      return MediaContentType.jpeg;
    }
    if (normalizedName.endsWith('.png')) {
      return MediaContentType.png;
    }
    if (normalizedName.endsWith('.webp')) {
      return MediaContentType.webp;
    }
    if (normalizedName.endsWith('.pdf')) {
      return MediaContentType.pdf;
    }
  }

  return null;
}

enum _MobileAnyChoice { camera, gallery, pdf }

/// Real cross-platform media picker using `image_picker` (camera/gallery choice
/// on mobile/tablet) for image surfaces and `file_picker` for PDF selection and
/// Web/desktop file picking.
class PlatformMediaPicker implements MediaPickerAdapter {
  PlatformMediaPicker({
    ImageSourcePickerFn? pickImageWithSource,
    FileExtensionsPickerFn? pickFileWithExtensions,
    bool? useCameraGallerySheetOverride,
  })  : _pickImageWithSource = pickImageWithSource ?? _defaultPickImage,
        _pickFileWithExtensions = pickFileWithExtensions ?? _defaultPickFile,
        _useCameraGallerySheetOverride = useCameraGallerySheetOverride;

  static const List<String> _imageExtensions = <String>[
    'jpg',
    'jpeg',
    'png',
    'webp',
  ];
  static const List<String> _pdfExtensions = <String>['pdf'];
  static const List<String> _anyExtensions = <String>[
    'jpg',
    'jpeg',
    'png',
    'webp',
    'pdf',
  ];

  final ImageSourcePickerFn _pickImageWithSource;
  final FileExtensionsPickerFn _pickFileWithExtensions;
  final bool? _useCameraGallerySheetOverride;

  bool get _useCameraGallerySheet {
    final override = _useCameraGallerySheetOverride;
    if (override != null) return override;
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  @override
  Future<MediaUploadRequest?> pickMedia({
    required BuildContext context,
    required MediaPickKind kind,
  }) async {
    PickedRawFile? raw;
    switch (kind) {
      case MediaPickKind.pdf:
        raw = await _pickFileWithExtensions(_pdfExtensions);
      case MediaPickKind.image:
        if (_useCameraGallerySheet) {
          final choice = await _showSourceSheet(context, includePdf: false);
          if (choice == null) return null;
          raw = switch (choice) {
            _MobileAnyChoice.camera =>
              await _pickImageWithSource(ImageSource.camera),
            _MobileAnyChoice.gallery =>
              await _pickImageWithSource(ImageSource.gallery),
            _MobileAnyChoice.pdf => null,
          };
        } else {
          raw = await _pickFileWithExtensions(_imageExtensions);
        }
      case MediaPickKind.any:
        if (_useCameraGallerySheet) {
          final choice = await _showSourceSheet(context, includePdf: true);
          if (choice == null) return null;
          raw = switch (choice) {
            _MobileAnyChoice.camera =>
              await _pickImageWithSource(ImageSource.camera),
            _MobileAnyChoice.gallery =>
              await _pickImageWithSource(ImageSource.gallery),
            _MobileAnyChoice.pdf =>
              await _pickFileWithExtensions(_pdfExtensions),
          };
        } else {
          raw = await _pickFileWithExtensions(_anyExtensions);
        }
    }

    if (raw == null || raw.bytes.isEmpty) {
      return null;
    }

    final resolved = resolveMediaContentType(
      bytes: raw.bytes,
      mimeType: raw.mimeType,
      fileName: raw.fileName,
    );
    if (resolved == null) {
      throw const ApiException(
        statusCode: 415,
        error: ApiError(
          code: ApiErrorCodes.unsupportedMediaType,
          message: 'Unsupported file type. Select a JPEG, PNG, WebP image or '
              'PDF document.',
        ),
      );
    }
    if (kind == MediaPickKind.pdf && resolved != MediaContentType.pdf) {
      throw const ApiException(
        statusCode: 415,
        error: ApiError(
          code: ApiErrorCodes.unsupportedMediaType,
          message: 'Please select a valid PDF document.',
        ),
      );
    }
    if (kind == MediaPickKind.image && !resolved.isImage) {
      throw const ApiException(
        statusCode: 415,
        error: ApiError(
          code: ApiErrorCodes.unsupportedMediaType,
          message: 'Please select a valid JPEG, PNG, or WebP photo.',
        ),
      );
    }

    return MediaUploadRequest(bytes: raw.bytes, contentType: resolved);
  }

  Future<_MobileAnyChoice?> _showSourceSheet(
    BuildContext context, {
    required bool includePdf,
  }) {
    return showModalBottomSheet<_MobileAnyChoice>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          key: const Key('media_source_picker_sheet'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  includePdf ? 'Attach Photo or PDF' : 'Attach Photo',
                  style: Theme.of(sheetContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('media_source_camera_button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(_MobileAnyChoice.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take Photo (Camera)'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('media_source_gallery_button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(_MobileAnyChoice.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Choose from Gallery'),
                ),
                if (includePdf) ...<Widget>[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const Key('media_source_pdf_button'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                    ),
                    onPressed: () =>
                        Navigator.of(sheetContext).pop(_MobileAnyChoice.pdf),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Choose PDF Document'),
                  ),
                ],
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('media_source_cancel_button'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                  ),
                  onPressed: () => Navigator.of(sheetContext).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Future<PickedRawFile?> _defaultPickImage(ImageSource source) async {
    final picker = ImagePicker();
    final xFile = await picker.pickImage(source: source);
    if (xFile == null) return null;
    final bytes = await xFile.readAsBytes();
    return PickedRawFile(
      bytes: bytes,
      fileName: xFile.name,
      mimeType: xFile.mimeType,
    );
  }

  static Future<PickedRawFile?> _defaultPickFile(
    List<String> allowedExtensions,
  ) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final file = result.files.first;
    var bytes = file.bytes;
    if (bytes == null && file.path != null && file.path!.isNotEmpty) {
      bytes = await XFile(file.path!).readAsBytes();
    }
    if (bytes == null) return null;
    return PickedRawFile(
      bytes: bytes,
      fileName: file.name,
    );
  }
}
