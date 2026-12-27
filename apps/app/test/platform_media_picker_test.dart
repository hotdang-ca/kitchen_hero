import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:kitchen_hero_app/src/media/platform_media_picker.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

final Uint8List _sampleJpegBytes = Uint8List.fromList(<int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
]);

final Uint8List _samplePngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
]);

final Uint8List _samplePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n%%EOF\n'),
);

void main() {
  group('PlatformMediaPicker', () {
    testWidgets(
      'mobile/tablet image pick presents camera vs gallery choice and invokes '
      'image_picker with chosen ImageSource',
      (tester) async {
        ImageSource? capturedSource;
        final picker = PlatformMediaPicker(
          useCameraGallerySheetOverride: true,
          pickImageWithSource: (source) async {
            capturedSource = source;
            return PickedRawFile(
              bytes: _sampleJpegBytes,
              fileName: 'photo.jpg',
              mimeType: 'image/jpeg',
            );
          },
          pickFileWithExtensions: (_) async =>
              fail('file_picker should not run for mobile image pick'),
        );

        MediaUploadRequest? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await picker.pickMedia(
                        context: context,
                        kind: MediaPickKind.image,
                      );
                    },
                    child: const Text('Pick'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Pick'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('media_source_camera_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('media_source_gallery_button')),
          findsOneWidget,
        );
        expectGloveFriendlyTargets(
          tester,
          find.byKey(const Key('media_source_picker_sheet')),
        );

        await tester.tap(find.byKey(const Key('media_source_camera_button')));
        await tester.pumpAndSettle();

        expect(capturedSource, ImageSource.camera);
        expect(result, isNotNull);
        expect(result!.contentType, MediaContentType.jpeg);
        expect(result!.bytes, equals(_sampleJpegBytes));
      },
    );

    testWidgets(
      'web/desktop image pick invokes file_picker with image extensions and '
      'detects PNG from magic bytes',
      (tester) async {
        List<String>? capturedExtensions;
        final picker = PlatformMediaPicker(
          useCameraGallerySheetOverride: false,
          pickImageWithSource: (_) async =>
              fail('image_picker should not run on web/desktop'),
          pickFileWithExtensions: (extensions) async {
            capturedExtensions = extensions;
            return PickedRawFile(
              bytes: _samplePngBytes,
              fileName: 'kitchen_check.png',
            );
          },
        );

        MediaUploadRequest? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await picker.pickMedia(
                        context: context,
                        kind: MediaPickKind.image,
                      );
                    },
                    child: const Text('Pick'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Pick'));
        await tester.pumpAndSettle();

        expect(capturedExtensions, containsAll(<String>['jpg', 'png', 'webp']));
        expect(result, isNotNull);
        expect(result!.contentType, MediaContentType.png);
        expect(result!.bytes, equals(_samplePngBytes));
      },
    );

    testWidgets(
      'PDF pick invokes file_picker with pdf extension on all platforms',
      (tester) async {
        List<String>? capturedExtensions;
        final picker = PlatformMediaPicker(
          useCameraGallerySheetOverride: true,
          pickImageWithSource: (_) async =>
              fail('image_picker should not run for PDF pick'),
          pickFileWithExtensions: (extensions) async {
            capturedExtensions = extensions;
            return PickedRawFile(
              bytes: _samplePdfBytes,
              fileName: 'invoice_1042.pdf',
            );
          },
        );

        MediaUploadRequest? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await picker.pickMedia(
                        context: context,
                        kind: MediaPickKind.pdf,
                      );
                    },
                    child: const Text('Pick PDF'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Pick PDF'));
        await tester.pumpAndSettle();

        expect(capturedExtensions, equals(<String>['pdf']));
        expect(result, isNotNull);
        expect(result!.contentType, MediaContentType.pdf);
        expect(result!.bytes, equals(_samplePdfBytes));
      },
    );
  });
}
