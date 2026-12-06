import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/storage/object_storage_client.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

@immutable
class ReadinessCheckOutcome {
  const ReadinessCheckOutcome.ready(this.status) : errorEnvelope = null;

  const ReadinessCheckOutcome.unavailable(this.errorEnvelope) : status = null;

  final ReadinessStatus? status;
  final ApiErrorEnvelope? errorEnvelope;

  bool get isReady => status != null;
}

class HealthService {
  HealthService({
    required Pool<void> pool,
    required BistroSettingsStore bistroSettingsStore,
    required ObjectStorageClient objectStorage,
    Clock? clock,
  })  : _pool = pool,
        _bistroSettingsStore = bistroSettingsStore,
        _objectStorage = objectStorage,
        _clock = clock ?? systemClock;

  static const String serviceName = 'kitchen_hero_api';

  final Pool<void> _pool;
  final BistroSettingsStore _bistroSettingsStore;
  final ObjectStorageClient _objectStorage;
  final Clock _clock;

  LivenessStatus checkLiveness() {
    return LivenessStatus(
      status: HealthStatuses.ok,
      service: serviceName,
      timestampUtc: _clock(),
    );
  }

  Future<ReadinessCheckOutcome> checkReadiness() async {
    final results = await Future.wait<Object>(<Future<Object>>[
      _probePostgres(),
      _probeObjectStorage(),
    ]);

    final postgresProbe = results[0] as _PostgresProbeResult;
    final storageHealth = results[1] as DependencyHealth;
    final nowUtc = _clock();

    if (postgresProbe.health.healthy &&
        postgresProbe.settings != null &&
        storageHealth.healthy) {
      final settings = postgresProbe.settings!;
      return ReadinessCheckOutcome.ready(
        ReadinessStatus(
          status: HealthStatuses.ok,
          service: serviceName,
          bistroName: settings.bistroName,
          bistroTimezone: settings.bistroTimezone,
          timestampUtc: nowUtc,
          postgres: postgresProbe.health,
          objectStorage: storageHealth,
        ),
      );
    }

    return ReadinessCheckOutcome.unavailable(
      ApiErrorEnvelope(
        error: ApiError(
          code: ApiErrorCodes.serviceUnavailable,
          message: 'One or more required dependencies are unavailable.',
          details: <String, Object?>{
            'service': serviceName,
            'timestampUtc': nowUtc.toUtc().toIso8601String(),
            'dependencies': <String, Object?>{
              'postgres': postgresProbe.health.toJson(),
              'objectStorage': storageHealth.toJson(),
            },
          },
        ),
      ),
    );
  }

  Future<_PostgresProbeResult> _probePostgres() async {
    try {
      await _pool.execute('SELECT 1');
      final settings = await _bistroSettingsStore.getSettings();
      return _PostgresProbeResult(
        health: const DependencyHealth(healthy: true),
        settings: settings,
      );
    } on Exception catch (error) {
      return _PostgresProbeResult(
        health: DependencyHealth(
          healthy: false,
          message: error.toString(),
        ),
      );
    }
  }

  Future<DependencyHealth> _probeObjectStorage() async {
    try {
      await _objectStorage.verifyBucketAccessible();
      return const DependencyHealth(healthy: true);
    } on Exception catch (error) {
      return DependencyHealth(
        healthy: false,
        message: error.toString(),
      );
    }
  }
}

class _PostgresProbeResult {
  const _PostgresProbeResult({
    required this.health,
    this.settings,
  });

  final DependencyHealth health;
  final BistroSettings? settings;
}
