import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/app_test_harness.dart';

/// Minimal valid 1x1 PNG image bytes.
final Uint8List _validPngBytes = Uint8List.fromList(<int>[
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

/// Larger valid PNG payload (same PNG with trailing padding bytes) used to
/// verify client-side image compression reduces bytes prior to upload.
final Uint8List _uncompressedPngBytes = Uint8List.fromList(<int>[
  ..._validPngBytes,
  ...List<int>.filled(64, 0),
]);

final Uint8List _samplePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj <<>> endobj\n%%EOF\n'),
);

ReadinessStatus _healthyReadiness() {
  return ReadinessStatus(
    status: HealthStatuses.ok,
    service: 'kitchen_hero_api',
    bistroName: "Shelly's Indigenous Bistro",
    bistroTimezone: 'America/Winnipeg',
    timestampUtc: DateTime.utc(2026, 12, 9, 21),
    postgres: const DependencyHealth(healthy: true),
    objectStorage: const DependencyHealth(healthy: true),
  );
}

const StaffMemberProfile _adminStaff = StaffMemberProfile(
  id: '11111111-1111-4111-8111-111111111111',
  displayName: 'Bistro Admin',
  email: 'admin@shellysbistro.local',
  roles: <StaffRole>[StaffRole.admin],
  isActive: true,
);

const StaffMemberProfile _driverStaff = StaffMemberProfile(
  id: '22222222-2222-4222-8222-222222222222',
  displayName: 'Maya Driver',
  email: 'maya@shellysbistro.local',
  roles: <StaffRole>[StaffRole.driver],
  isActive: true,
);

const StaffMemberProfile _samCook = StaffMemberProfile(
  id: '33333333-3333-4333-8333-333333333333',
  displayName: 'Sam Cook',
  roles: <StaffRole>[StaffRole.cook],
  isActive: true,
);

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(Key('pin_key_$digit')));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  group(
    'Authorized media upload & preview flow '
    '(Seam 2: in-memory transport fake)',
    () {
      testWidgets(
        'individually authenticated Staff Member compresses and uploads an '
        'image, previews it via authorized download, uploads a PDF bypassing '
        'image compression, and sees clear errors for oversized uploads',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )..registerStaffMember(_driverStaff, password: 'driver-password');

          final session = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'maya@shellysbistro.local',
              password: 'driver-password',
            ),
          );
          final storage = InMemorySessionStorage();
          await storage.writeSession(session);

          final queuedPicks = <MediaUploadRequest>[
            MediaUploadRequest(
              bytes: _uncompressedPngBytes,
              contentType: MediaContentType.png,
            ),
            MediaUploadRequest(
              bytes: _samplePdfBytes,
              contentType: MediaContentType.pdf,
            ),
            MediaUploadRequest(
              bytes: Uint8List(512),
              contentType: MediaContentType.pdf,
            ),
          ];
          var pickIndex = 0;
          var compressionCalls = 0;

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
            mediaPicker: () async => queuedPicks[pickIndex++],
            imageCompressor: (input) async {
              compressionCalls += 1;
              return MediaUploadRequest(
                bytes: _validPngBytes,
                contentType: MediaContentType.png,
              );
            },
          );

          await harness.pumpApp(tester, viewportSize: const Size(430, 860));
          await tester.pumpAndSettle();

          // 1. Upload PNG image -> runs compression hook and previews image.
          final uploadButton = find.byKey(const Key('media_upload_button'));
          expect(uploadButton, findsOneWidget);
          await tester.ensureVisible(uploadButton);
          await tester.tap(uploadButton);
          await tester.pumpAndSettle();

          expect(compressionCalls, 1);
          expect(transport.storedMedia, hasLength(1));
          final uploadedImg = transport.storedMedia.first;
          expect(uploadedImg.byteSize, _validPngBytes.length);
          expect(uploadedImg.staffMemberId, _driverStaff.id);
          expect(uploadedImg.stationId, isNull);

          expect(
            find.byKey(const Key('media_preview_image')),
            findsOneWidget,
          );
          expect(find.textContaining('PNG Image'), findsOneWidget);
          expect(
            find.textContaining('${_validPngBytes.length} bytes'),
            findsOneWidget,
          );

          // 2. Upload PDF -> bypasses image compressor and renders PDF preview.
          await tester.ensureVisible(uploadButton);
          await tester.tap(uploadButton);
          await tester.pumpAndSettle();

          expect(compressionCalls, 1);
          expect(transport.storedMedia, hasLength(2));
          expect(find.byKey(const Key('media_preview_pdf')), findsOneWidget);
          expect(
            find.text('PDF Document • ${_samplePdfBytes.length} bytes'),
            findsOneWidget,
          );

          // Reload preview re-fetches authorized bytes cleanly.
          final reloadButton = find.byKey(
            const Key('media_reload_preview_button'),
          );
          await tester.ensureVisible(reloadButton);
          await tester.tap(reloadButton);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('media_preview_pdf')), findsOneWidget);

          // 3. Oversized upload surfaces clear error feedback without storing.
          transport.maxMediaUploadBytes = 256;
          await tester.ensureVisible(uploadButton);
          await tester.tap(uploadButton);
          await tester.pumpAndSettle();

          expect(transport.storedMedia, hasLength(2));
          expect(
            find.textContaining('exceeds maximum allowed size'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'paired Station tablet requires PIN verification before uploading, '
        'attributes uploaded media to both Staff Member and Station, renders '
        'authorized preview, and clears preview on Done / Switch',
        (tester) async {
          final transport = InMemoryKitchenHeroTransport.healthy(
            readiness: _healthyReadiness(),
          )
            ..registerStaffMember(_adminStaff, password: 'admin-password')
            ..registerStaffMember(_samCook, pin: '4829');

          final adminSession = await transport.loginIndividual(
            const IndividualLoginRequest(
              email: 'admin@shellysbistro.local',
              password: 'admin-password',
            ),
          );
          final station = await transport.createStation(
            accessToken: adminSession.accessToken,
            request: const CreateStationRequest(
              name: 'Main Kitchen',
              defaultView: StationDefaultView.kitchen,
            ),
          );
          final code = await transport.generateStationPairingCode(
            accessToken: adminSession.accessToken,
            stationId: station.id,
          );
          final stationSession = await transport.pairStation(
            PairStationRequest(pairingCode: code.pairingCode),
          );

          final storage = InMemorySessionStorage();
          await storage.writeStationSession(stationSession);

          final harness = AppTestHarness(
            transport: transport,
            sessionStorage: storage,
            mediaPicker: () async => MediaUploadRequest(
              bytes: _validPngBytes,
              contentType: MediaContentType.png,
            ),
          );

          await harness.pumpApp(tester, viewportSize: const Size(1024, 768));
          await tester.pumpAndSettle();

          // Neutral Station mode does not expose media upload until PIN entry.
          expect(find.byKey(const Key('media_upload_button')), findsNothing);

          // Tap Sam Cook avatar and enter PIN 4829.
          await tester.tap(
            find.byKey(Key('station_staff_avatar_${_samCook.id}')),
          );
          await tester.pumpAndSettle();
          await _enterPin(tester, '4829');

          expect(find.text('Acting as: Sam Cook'), findsOneWidget);

          // Upload button meets glove-friendly >= 56px touch target height.
          final uploadButton = find.byKey(const Key('media_upload_button'));
          expect(uploadButton, findsOneWidget);
          expect(
            tester.getSize(uploadButton).height,
            greaterThanOrEqualTo(56),
          );

          await tester.ensureVisible(uploadButton);
          await tester.tap(uploadButton);
          await tester.pumpAndSettle();

          expect(transport.storedMedia, hasLength(1));
          final uploaded = transport.storedMedia.first;
          expect(uploaded.staffMemberId, _samCook.id);
          expect(uploaded.stationId, station.id);
          expect(
            find.byKey(const Key('media_preview_image')),
            findsOneWidget,
          );

          // Tapping Done / Switch clears acting session and preview.
          await tester.tap(
            find.byKey(const Key('station_done_switch_button')),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('media_preview_image')), findsNothing);
          expect(find.text('Select Staff Member'), findsOneWidget);
        },
      );
    },
  );
}
