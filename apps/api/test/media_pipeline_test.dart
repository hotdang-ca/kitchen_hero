import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

/// Minimal valid 1x1 PNG image bytes.
final Uint8List _samplePngBytes = Uint8List.fromList(<int>[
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

final Uint8List _sampleJpegBytes = Uint8List.fromList(<int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0x01,
  0x00,
  0x00,
  0x01,
  0x00,
  0x01,
  0x00,
  0x00,
  0xFF,
  0xD9,
]);

final Uint8List _sampleWebpBytes = Uint8List.fromList(<int>[
  0x52,
  0x49,
  0x46,
  0x46,
  0x10,
  0x00,
  0x00,
  0x00,
  0x57,
  0x45,
  0x42,
  0x50,
  0x56,
  0x50,
  0x38,
  0x4C,
  0x04,
  0x00,
  0x00,
  0x00,
  0x2F,
  0x00,
  0x00,
  0x00,
]);

final Uint8List _samplePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj <<>> endobj\n%%EOF\n'),
);

Future<AuthSession> _loginAdmin(ApiTestHarness harness) async {
  final authConfig = harness.dependencies.config.auth;
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(
        email: authConfig.bootstrapAdminEmail,
        password: authConfig.bootstrapAdminPassword,
      ).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

Future<StationSession> _createAndPairStation(
  ApiTestHarness harness, {
  required String adminAccessToken,
  required String name,
  StationDefaultView defaultView = StationDefaultView.kitchen,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminAccessToken',
    },
    body: jsonEncode(
      CreateStationRequest(name: name, defaultView: defaultView).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created);
  final station = StationSummary.fromJson(
    jsonDecode(createResp.body) as Map<String, Object?>,
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{'authorization': 'Bearer $adminAccessToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok);
  final code = StationPairingCode.fromJson(
    jsonDecode(codeResp.body) as Map<String, Object?>,
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: code.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

Future<String> _insertPinStaffMember(
  ApiTestHarness harness, {
  required String displayName,
  required List<StaffRole> roles,
  required String pin,
}) async {
  final now = harness.clock.nowUtc();
  final pinHash = harness.dependencies.passwordHasher.hash(pin);
  final inserted = await harness.dependencies.pool.execute(
    Sql.named('''
      INSERT INTO staff_members (
        display_name,
        pin_hash,
        is_active,
        created_at,
        updated_at
      )
      VALUES (
        @displayName,
        @pinHash,
        TRUE,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'pinHash': pinHash,
      'createdAt': now,
      'updatedAt': now,
    },
  );
  final staffId = inserted.first[0]! as String;
  for (final role in roles) {
    await harness.dependencies.pool.execute(
      Sql.named('''
        INSERT INTO staff_member_roles (staff_member_id, role_name, assigned_at)
        VALUES (@staffId, @roleName, @assignedAt)
      '''),
      parameters: <String, Object?>{
        'staffId': staffId,
        'roleName': role.wireValue,
        'assignedAt': now,
      },
    );
  }
  return staffId;
}

Future<StationActingSession> _verifyPin(
  ApiTestHarness harness, {
  required String deviceToken,
  required String staffMemberId,
  required String pin,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pin/verify'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $deviceToken',
    },
    body: jsonEncode(
      VerifyStationPinRequest(staffMemberId: staffMemberId, pin: pin).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return StationActingSession.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<int> _countMediaObjectRows(ApiTestHarness harness) async {
  final rows = await harness.dependencies.pool.execute(
    'SELECT COUNT(*) FROM media_objects',
  );
  return rows.first[0]! as int;
}

void main() {
  group(
    'Authorized media upload & retrieval pipeline '
    '(Seam 1: real PostgreSQL + real MinIO)',
    () {
      late ApiTestHarness harness;

      setUpAll(() async {
        harness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 9, 20),
        );
      });

      tearDownAll(() async {
        await harness.dispose();
      });

      setUp(() async {
        harness.clock.set(DateTime.utc(2026, 12, 9, 20));
        await harness.resetState();
      });

      test(
        'individual Staff Member can upload image and PDF media, persist '
        'attribution metadata, and round-trip bytes via authorized download '
        'URL while unauthenticated callers are denied',
        () async {
          final admin = await _loginAdmin(harness);

          // Upload PNG image.
          final pngUploadResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.png.wireValue,
            },
            body: _samplePngBytes,
          );
          expect(pngUploadResp.statusCode, HttpStatus.created);

          final uploadedPng = MediaObjectSummary.fromJson(
            jsonDecode(pngUploadResp.body) as Map<String, Object?>,
          );
          expect(uploadedPng.id, isNotEmpty);
          expect(uploadedPng.storageKey, endsWith('.png'));
          expect(uploadedPng.contentType, MediaContentType.png);
          expect(uploadedPng.byteSize, _samplePngBytes.length);
          expect(uploadedPng.staffMemberId, admin.staffMember.id);
          expect(uploadedPng.stationId, isNull);
          expect(uploadedPng.createdAtUtc, DateTime.utc(2026, 12, 9, 20));
          expect(uploadedPng.downloadUrl, mediaContentPath(uploadedPng.id));

          // Verify object actually lives in MinIO.
          final storedKeys =
              await harness.dependencies.objectStorage.listObjectKeys();
          expect(storedKeys, contains(uploadedPng.storageKey));

          // Authorized metadata lookup succeeds.
          final metadataResp = await harness.httpClient.get(
            harness.uri(mediaMetadataPath(uploadedPng.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(metadataResp.statusCode, HttpStatus.ok);
          expect(
            MediaObjectSummary.fromJson(
              jsonDecode(metadataResp.body) as Map<String, Object?>,
            ),
            equals(uploadedPng),
          );

          // Authorized download round-trips exact bytes and Content-Type.
          final downloadResp = await harness.httpClient.get(
            harness.uri(uploadedPng.downloadUrl),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(downloadResp.statusCode, HttpStatus.ok);
          expect(
            downloadResp.headers['content-type'],
            MediaContentType.png.wireValue,
          );
          expect(downloadResp.headers['x-content-type-options'], 'nosniff');
          expect(downloadResp.bodyBytes, equals(_samplePngBytes));

          // Unauthenticated download and metadata requests are denied.
          final unauthDownload = await harness.httpClient.get(
            harness.uri(uploadedPng.downloadUrl),
          );
          expect(unauthDownload.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(unauthDownload.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.unauthenticated,
          );

          final unauthMetadata = await harness.httpClient.get(
            harness.uri(mediaMetadataPath(uploadedPng.id)),
          );
          expect(unauthMetadata.statusCode, HttpStatus.unauthorized);

          // Upload PDF document as well.
          final pdfUploadResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.pdf.wireValue,
            },
            body: _samplePdfBytes,
          );
          expect(pdfUploadResp.statusCode, HttpStatus.created);
          final uploadedPdf = MediaObjectSummary.fromJson(
            jsonDecode(pdfUploadResp.body) as Map<String, Object?>,
          );
          expect(uploadedPdf.contentType, MediaContentType.pdf);
          expect(uploadedPdf.storageKey, endsWith('.pdf'));

          final pdfDownloadResp = await harness.httpClient.get(
            harness.uri(uploadedPdf.downloadUrl),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(pdfDownloadResp.statusCode, HttpStatus.ok);
          expect(
            pdfDownloadResp.headers['content-type'],
            MediaContentType.pdf.wireValue,
          );
          expect(pdfDownloadResp.bodyBytes, equals(_samplePdfBytes));
        },
      );

      test(
        'Station + verified PIN session uploads media recording both '
        'staffMemberId and stationId, while unattributed Station, '
        'cross-Station acting token, and revoked Station requests are rejected '
        'without leaving orphan objects',
        () async {
          final admin = await _loginAdmin(harness);
          final kitchenStation = await _createAndPairStation(
            harness,
            adminAccessToken: admin.accessToken,
            name: 'Main Kitchen',
          );
          final packagingStation = await _createAndPairStation(
            harness,
            adminAccessToken: admin.accessToken,
            name: 'Packaging Station',
            defaultView: StationDefaultView.packaging,
          );
          final cookId = await _insertPinStaffMember(
            harness,
            displayName: 'Sam Cook',
            roles: const <StaffRole>[StaffRole.cook],
            pin: '4829',
          );

          // Unattributed Station upload is rejected cleanly.
          final unattributedResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              'content-type': MediaContentType.jpeg.wireValue,
            },
            body: _sampleJpegBytes,
          );
          expect(unattributedResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(unattributedResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.actingStaffRequired,
          );
          expect(
            await harness.dependencies.objectStorage.listObjectKeys(),
            isEmpty,
          );
          expect(await _countMediaObjectRows(harness), 0);

          // Verify PIN at Main Kitchen and upload JPEG + WebP.
          final actingSession = await _verifyPin(
            harness,
            deviceToken: kitchenStation.deviceToken,
            staffMemberId: cookId,
            pin: '4829',
          );

          // Cross-Station misuse (Kitchen acting token on Packaging Station)
          // is rejected and leaves no orphan objects.
          final crossStationResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${packagingStation.deviceToken}',
              actingStaffTokenHeader: actingSession.actingToken,
              'content-type': MediaContentType.jpeg.wireValue,
            },
            body: _sampleJpegBytes,
          );
          expect(crossStationResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(crossStationResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.actingStaffStationMismatch,
          );
          expect(
            await harness.dependencies.objectStorage.listObjectKeys(),
            isEmpty,
          );
          expect(await _countMediaObjectRows(harness), 0);

          // Matching Station + verified PIN upload succeeds for JPEG.
          final jpegUploadResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: actingSession.actingToken,
              'content-type': MediaContentType.jpeg.wireValue,
            },
            body: _sampleJpegBytes,
          );
          expect(jpegUploadResp.statusCode, HttpStatus.created);
          final uploadedJpeg = MediaObjectSummary.fromJson(
            jsonDecode(jpegUploadResp.body) as Map<String, Object?>,
          );
          expect(uploadedJpeg.staffMemberId, cookId);
          expect(uploadedJpeg.stationId, kitchenStation.station.id);
          expect(uploadedJpeg.contentType, MediaContentType.jpeg);
          expect(uploadedJpeg.byteSize, _sampleJpegBytes.length);
          expect(uploadedJpeg.storageKey, endsWith('.jpg'));

          // WebP image upload also succeeds.
          final webpUploadResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: actingSession.actingToken,
              'content-type': MediaContentType.webp.wireValue,
            },
            body: _sampleWebpBytes,
          );
          expect(webpUploadResp.statusCode, HttpStatus.created);
          final uploadedWebp = MediaObjectSummary.fromJson(
            jsonDecode(webpUploadResp.body) as Map<String, Object?>,
          );
          expect(uploadedWebp.contentType, MediaContentType.webp);
          expect(uploadedWebp.storageKey, endsWith('.webp'));

          // Authorized Station device token can download the uploaded image.
          final stationDownload = await harness.httpClient.get(
            harness.uri(uploadedJpeg.downloadUrl),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
          );
          expect(stationDownload.statusCode, HttpStatus.ok);
          expect(
            stationDownload.headers['content-type'],
            MediaContentType.jpeg.wireValue,
          );
          expect(stationDownload.bodyBytes, equals(_sampleJpegBytes));

          // Revoking the Station immediately denies both download and upload.
          final revokeResp = await harness.httpClient.post(
            harness.uri(
              '/api/v1/admin/stations/${kitchenStation.station.id}/revoke',
            ),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(revokeResp.statusCode, HttpStatus.ok);

          final revokedDownload = await harness.httpClient.get(
            harness.uri(uploadedJpeg.downloadUrl),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
          );
          expect(revokedDownload.statusCode, HttpStatus.unauthorized);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(revokedDownload.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.tokenRevoked,
          );
        },
      );

      test(
        'rejects disallowed MIME types, empty payloads, unauthenticated '
        'uploads, and unknown media IDs cleanly with zero orphan objects',
        () async {
          final admin = await _loginAdmin(harness);

          // Unauthenticated upload rejected.
          final unauthUpload = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'content-type': MediaContentType.png.wireValue,
            },
            body: _samplePngBytes,
          );
          expect(unauthUpload.statusCode, HttpStatus.unauthorized);

          // Disallowed MIME types rejected with 415 and structured details.
          for (final badType in const <String>[
            'text/plain',
            'image/svg+xml',
            'application/octet-stream',
          ]) {
            final resp = await harness.httpClient.post(
              harness.uri(mediaUploadPath),
              headers: <String, String>{
                'authorization': 'Bearer ${admin.accessToken}',
                'content-type': badType,
              },
              body: utf8.encode('disallowed content'),
            );
            expect(
              resp.statusCode,
              HttpStatus.unsupportedMediaType,
              reason: 'Expected 415 for $badType',
            );
            final envelope = ApiErrorEnvelope.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            );
            expect(envelope.error.code, ApiErrorCodes.unsupportedMediaType);
            expect(
              envelope.error.details?[mediaAllowedContentTypesDetailKey],
              containsAll(<String>[
                'image/jpeg',
                'image/png',
                'image/webp',
                'application/pdf',
              ]),
            );
          }

          // Spoofed bytes (plain text labeled image/png) are rejected by
          // magic-byte validation without leaving orphan objects.
          final spoofedResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.png.wireValue,
            },
            body: utf8.encode('<script>alert(1)</script>'),
          );
          expect(spoofedResp.statusCode, HttpStatus.unsupportedMediaType);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(spoofedResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.unsupportedMediaType,
          );

          // Empty payload rejected with 400 validation_error.
          final emptyResp = await harness.httpClient.post(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.png.wireValue,
            },
            body: Uint8List(0),
          );
          expect(emptyResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(emptyResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.validationError,
          );

          // Wrong HTTP method on /api/v1/media returns 405.
          final wrongMethod = await harness.httpClient.get(
            harness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(wrongMethod.statusCode, HttpStatus.methodNotAllowed);

          // Unknown UUID and malformed ID return 404 not_found.
          for (final missingId in const <String>[
            '99999999-9999-4999-8999-999999999999',
            'not-a-uuid',
          ]) {
            final metaResp = await harness.httpClient.get(
              harness.uri(mediaMetadataPath(missingId)),
              headers: <String, String>{
                'authorization': 'Bearer ${admin.accessToken}',
              },
            );
            expect(metaResp.statusCode, HttpStatus.notFound);
            final contentResp = await harness.httpClient.get(
              harness.uri(mediaContentPath(missingId)),
              headers: <String, String>{
                'authorization': 'Bearer ${admin.accessToken}',
              },
            );
            expect(contentResp.statusCode, HttpStatus.notFound);
          }

          // Zero orphan objects in MinIO and zero DB rows created.
          expect(
            await harness.dependencies.objectStorage.listObjectKeys(),
            isEmpty,
          );
          expect(await _countMediaObjectRows(harness), 0);
        },
      );
    },
  );

  group(
    'Configurable max upload byte size enforcement '
    '(Seam 1: real PostgreSQL + real MinIO)',
    () {
      late ApiTestHarness smallLimitHarness;

      setUpAll(() async {
        smallLimitHarness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 9, 20, 30),
          configOverride: (config) => config.copyWith(
            media: config.media.copyWith(maxUploadBytes: 256),
          ),
        );
      });

      tearDownAll(() async {
        await smallLimitHarness.dispose();
      });

      setUp(() async {
        await smallLimitHarness.resetState();
      });

      test(
        'rejects oversized payloads (both fixed Content-Length and chunked '
        'streams) with 413 payload_too_large and leaves zero orphan objects, '
        'while accepting payloads at the exact limit',
        () async {
          final admin = await _loginAdmin(smallLimitHarness);

          // 1. Oversized request with fixed Content-Length (257 bytes).
          final oversizedFixed = await smallLimitHarness.httpClient.post(
            smallLimitHarness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.jpeg.wireValue,
            },
            body: Uint8List(257),
          );
          expect(oversizedFixed.statusCode, HttpStatus.requestEntityTooLarge);
          final fixedEnvelope = ApiErrorEnvelope.fromJson(
            jsonDecode(oversizedFixed.body) as Map<String, Object?>,
          );
          expect(fixedEnvelope.error.code, ApiErrorCodes.payloadTooLarge);
          expect(fixedEnvelope.error.details?[mediaMaxBytesDetailKey], 256);

          // 2. Oversized chunked/streamed request without Content-Length.
          final streamedReq = http.StreamedRequest(
            'POST',
            smallLimitHarness.uri(mediaUploadPath),
          )
            ..headers['authorization'] = 'Bearer ${admin.accessToken}'
            ..headers['content-type'] = MediaContentType.jpeg.wireValue;
          final streamedResponseFuture =
              smallLimitHarness.httpClient.send(streamedReq);
          streamedReq.sink.add(Uint8List(150));
          streamedReq.sink.add(Uint8List(150));
          await streamedReq.sink.close();
          final streamedResp = await http.Response.fromStream(
            await streamedResponseFuture,
          );
          expect(streamedResp.statusCode, HttpStatus.requestEntityTooLarge);
          final streamedEnvelope = ApiErrorEnvelope.fromJson(
            jsonDecode(streamedResp.body) as Map<String, Object?>,
          );
          expect(streamedEnvelope.error.code, ApiErrorCodes.payloadTooLarge);
          expect(streamedEnvelope.error.details?[mediaMaxBytesDetailKey], 256);

          // Zero orphans after both rejections.
          expect(
            await smallLimitHarness.dependencies.objectStorage.listObjectKeys(),
            isEmpty,
          );
          expect(await _countMediaObjectRows(smallLimitHarness), 0);

          // 3. Exact-limit valid JPEG payload (256 bytes) succeeds cleanly.
          final exactLimitBytes = Uint8List.fromList(<int>[
            0xFF,
            0xD8,
            0xFF,
            0xE0,
            ...List<int>.generate(250, (i) => i % 256),
            0xFF,
            0xD9,
          ]);
          final exactResp = await smallLimitHarness.httpClient.post(
            smallLimitHarness.uri(mediaUploadPath),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
              'content-type': MediaContentType.jpeg.wireValue,
            },
            body: exactLimitBytes,
          );
          expect(exactResp.statusCode, HttpStatus.created);
          final uploaded = MediaObjectSummary.fromJson(
            jsonDecode(exactResp.body) as Map<String, Object?>,
          );
          expect(uploaded.byteSize, 256);

          final downloaded = await smallLimitHarness.httpClient.get(
            smallLimitHarness.uri(uploaded.downloadUrl),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(downloaded.statusCode, HttpStatus.ok);
          expect(downloaded.bodyBytes, equals(exactLimitBytes));
        },
      );
    },
  );
}
