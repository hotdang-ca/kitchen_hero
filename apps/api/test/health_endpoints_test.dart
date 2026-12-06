import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

void main() {
  group('Health API endpoints (Seam 1: live HTTP + Postgres + MinIO)', () {
    late ApiTestHarness harness;

    setUpAll(() async {
      harness = await ApiTestHarness.start(
        initialTimeUtc: DateTime.utc(2026, 12, 6, 15),
      );
    });

    tearDownAll(() async {
      await harness.dispose();
    });

    setUp(() async {
      harness.clock.set(DateTime.utc(2026, 12, 6, 15));
      await harness.resetState();
    });

    test('GET /api/v1/health/live returns 200 with injectable UTC clock',
        () async {
      harness.clock.advance(const Duration(minutes: 12));

      final response = await harness.httpClient.get(
        harness.uri('/api/v1/health/live'),
      );

      expect(response.statusCode, HttpStatus.ok);
      final body = jsonDecode(response.body) as Map<String, Object?>;
      final status = LivenessStatus.fromJson(body);

      expect(status.status, 'ok');
      expect(status.service, 'kitchen_hero_api');
      expect(status.timestampUtc, equals(DateTime.utc(2026, 12, 6, 15, 12)));
    });

    test(
      'GET /api/v1/health/ready returns 200 verifying live Postgres, MinIO, '
      'and bistro timezone settings',
      () async {
        final response = await harness.httpClient.get(
          harness.uri('/api/v1/health/ready'),
        );

        expect(response.statusCode, HttpStatus.ok);
        final body = jsonDecode(response.body) as Map<String, Object?>;
        final readiness = ReadinessStatus.fromJson(body);

        expect(readiness.isReady, isTrue);
        expect(readiness.service, 'kitchen_hero_api');
        expect(readiness.bistroName, "Shelly's Indigenous Bistro");
        expect(readiness.bistroTimezone, 'America/Winnipeg');
        expect(
          readiness.timestampUtc,
          equals(DateTime.utc(2026, 12, 6, 15)),
        );
        expect(readiness.postgres.healthy, isTrue);
        expect(readiness.objectStorage.healthy, isTrue);
      },
    );

    test(
      'GET /api/v1/health/ready returns 503 structured ApiErrorEnvelope when '
      'MinIO bucket is unavailable',
      () async {
        final brokenMinioHarness = await ApiTestHarness.start(
          configOverride: (config) => config.copyWith(
            minioBucket: 'nonexistent-bucket-for-health-test',
          ),
          skipBucketReset: true,
        );
        addTearDown(brokenMinioHarness.dispose);

        final response = await brokenMinioHarness.httpClient.get(
          brokenMinioHarness.uri('/api/v1/health/ready'),
        );

        expect(response.statusCode, HttpStatus.serviceUnavailable);
        final body = jsonDecode(response.body) as Map<String, Object?>;
        final envelope = ApiErrorEnvelope.fromJson(body);

        expect(envelope.error.code, 'service_unavailable');
        expect(envelope.error.details, isNotNull);

        final deps = Map<String, Object?>.from(
          envelope.error.details!['dependencies']! as Map<Object?, Object?>,
        );
        final pg = DependencyHealth.fromJson(
          Map<String, Object?>.from(deps['postgres']! as Map<Object?, Object?>),
        );
        final s3 = DependencyHealth.fromJson(
          Map<String, Object?>.from(
            deps['objectStorage']! as Map<Object?, Object?>,
          ),
        );

        expect(pg.healthy, isTrue);
        expect(s3.healthy, isFalse);
        expect(s3.message, isNotEmpty);
      },
    );

    test(
      'GET /api/v1/health/ready returns 503 structured ApiErrorEnvelope when '
      'PostgreSQL is unavailable',
      () async {
        final brokenPgHarness = await ApiTestHarness.start(
          configOverride: (config) => config.copyWith(postgresPort: 1),
          skipDatabaseBootstrap: true,
        );
        addTearDown(brokenPgHarness.dispose);

        final response = await brokenPgHarness.httpClient.get(
          brokenPgHarness.uri('/api/v1/health/ready'),
        );

        expect(response.statusCode, HttpStatus.serviceUnavailable);
        final body = jsonDecode(response.body) as Map<String, Object?>;
        final envelope = ApiErrorEnvelope.fromJson(body);

        expect(envelope.error.code, 'service_unavailable');
        final deps = Map<String, Object?>.from(
          envelope.error.details!['dependencies']! as Map<Object?, Object?>,
        );
        final pg = DependencyHealth.fromJson(
          Map<String, Object?>.from(deps['postgres']! as Map<Object?, Object?>),
        );
        final s3 = DependencyHealth.fromJson(
          Map<String, Object?>.from(
            deps['objectStorage']! as Map<Object?, Object?>,
          ),
        );

        expect(pg.healthy, isFalse);
        expect(pg.message, isNotEmpty);
        expect(s3.healthy, isTrue);
      },
    );

    test('unknown route returns 404 structured ApiErrorEnvelope', () async {
      final response = await http.get(harness.uri('/api/v1/does-not-exist'));

      expect(response.statusCode, HttpStatus.notFound);
      final body = jsonDecode(response.body) as Map<String, Object?>;
      final envelope = ApiErrorEnvelope.fromJson(body);
      expect(envelope.error.code, 'not_found');
    });
  });
}
