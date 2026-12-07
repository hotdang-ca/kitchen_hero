import 'dart:io';

import 'package:test/test.dart';

Directory _resolveRepoRoot() {
  for (final candidate in <Directory>[
    Directory.current,
    Directory('../..'),
  ]) {
    if (File('${candidate.path}/docker-compose.yml').existsSync() &&
        File('${candidate.path}/.env.example').existsSync()) {
      return candidate;
    }
  }
  return Directory.current;
}

/// Env keys read by ApiConfig that intentionally do not need to appear as
/// top-level entries in both docker-compose.yml and .env.example (e.g.,
/// container-internal overrides, test-only overrides, or optional tuning knobs
/// mapped from another key).
const Set<String> _excludedFromComposeAndEnvSync = <String>{
  'PORT',
  'POSTGRES_SSL_MODE',
  'MINIO_ACCESS_KEY',
  'MINIO_SECRET_KEY',
  'AUTH_BCRYPT_COST',
};

void main() {
  test(
    'every production env key read by ApiConfig is wired in docker-compose.yml '
    'and documented in .env.example',
    () {
      final repoRoot = _resolveRepoRoot();
      final apiConfigFile = File(
        '${repoRoot.path}/apps/api/lib/src/config/api_config.dart',
      );
      final composeFile = File('${repoRoot.path}/docker-compose.yml');
      final envExampleFile = File('${repoRoot.path}/.env.example');

      expect(apiConfigFile.existsSync(), isTrue);
      expect(composeFile.existsSync(), isTrue);
      expect(envExampleFile.existsSync(), isTrue);

      final apiConfigSource = apiConfigFile.readAsStringSync();
      final composeSource = composeFile.readAsStringSync();
      final envExampleSource = envExampleFile.readAsStringSync();

      // Discover all literal env keys passed to read('ENV_KEY', ...) plus the
      // explicit databaseKey/bucketKey arguments in ApiConfig.fromEnvironment.
      final readKeyMatches = RegExp(r"read\(\s*'([A-Z][A-Z0-9_]+)'")
          .allMatches(apiConfigSource)
          .map((match) => match.group(1)!)
          .toSet();
      final fromEnvKeys = <String>{
        ...readKeyMatches,
        'POSTGRES_DB',
        'MINIO_BUCKET',
      }..removeAll(_excludedFromComposeAndEnvSync);

      expect(fromEnvKeys, isNotEmpty);

      final envExampleKeys = RegExp('^([A-Z][A-Z0-9_]+)=', multiLine: true)
          .allMatches(envExampleSource)
          .map((match) => match.group(1)!)
          .toSet();

      final missingFromCompose = <String>[];
      final missingFromEnvExample = <String>[];

      for (final key in fromEnvKeys.toList()..sort()) {
        if (!composeSource.contains(key)) {
          missingFromCompose.add(key);
        }
        // MINIO_BUCKET is documented in .env.example; API_PORT is documented in
        // .env.example and mapped to container PORT in docker-compose.yml.
        if (!envExampleKeys.contains(key)) {
          missingFromEnvExample.add(key);
        }
      }

      expect(
        missingFromCompose,
        isEmpty,
        reason: 'Every production env key read by ApiConfig must be forwarded '
            'in docker-compose.yml so local container runs respect it.',
      );
      expect(
        missingFromEnvExample,
        isEmpty,
        reason: 'Every production env key read by ApiConfig must be documented '
            'in .env.example.',
      );
    },
  );
}
