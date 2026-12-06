import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

@immutable
class ApiConfig {
  const ApiConfig({
    required this.port,
    required this.postgresHost,
    required this.postgresPort,
    required this.postgresDatabase,
    required this.postgresUser,
    required this.postgresPassword,
    required this.postgresSslMode,
    required this.minioEndpoint,
    required this.minioAccessKey,
    required this.minioSecretKey,
    required this.minioBucket,
    required this.minioRegion,
    required this.bistroName,
    required this.bistroTimezone,
  });

  factory ApiConfig.fromEnvironment(
    Map<String, String> env, {
    String? defaultDatabase,
    String? defaultBucket,
  }) {
    String read(String key, String fallback) {
      final value = env[key]?.trim();
      return (value == null || value.isEmpty) ? fallback : value;
    }

    return ApiConfig(
      port: int.parse(read('PORT', '8080')),
      postgresHost: read('POSTGRES_HOST', 'localhost'),
      postgresPort: int.parse(read('POSTGRES_PORT', '5432')),
      postgresDatabase: defaultDatabase ?? read('POSTGRES_DB', 'kitchen_hero'),
      postgresUser: read('POSTGRES_USER', 'kitchen_hero'),
      postgresPassword: read('POSTGRES_PASSWORD', 'kitchen_hero_dev'),
      postgresSslMode: _parseSslMode(read('POSTGRES_SSL_MODE', 'disable')),
      minioEndpoint: Uri.parse(read('MINIO_ENDPOINT', 'http://localhost:9000')),
      minioAccessKey: read(
        'MINIO_ACCESS_KEY',
        read('MINIO_ROOT_USER', 'kitchen_hero_minio'),
      ),
      minioSecretKey: read(
        'MINIO_SECRET_KEY',
        read('MINIO_ROOT_PASSWORD', 'kitchen_hero_minio_dev'),
      ),
      minioBucket: defaultBucket ?? read('MINIO_BUCKET', 'kitchen-hero-media'),
      minioRegion: read('MINIO_REGION', 'us-east-1'),
      bistroName: read('BISTRO_NAME', "Shelly's Indigenous Bistro"),
      bistroTimezone: read('BISTRO_TIMEZONE', 'America/Winnipeg'),
    );
  }

  final int port;
  final String postgresHost;
  final int postgresPort;
  final String postgresDatabase;
  final String postgresUser;
  final String postgresPassword;
  final SslMode postgresSslMode;
  final Uri minioEndpoint;
  final String minioAccessKey;
  final String minioSecretKey;
  final String minioBucket;
  final String minioRegion;
  final String bistroName;
  final String bistroTimezone;

  ApiConfig copyWith({
    int? port,
    String? postgresHost,
    int? postgresPort,
    String? postgresDatabase,
    String? postgresUser,
    String? postgresPassword,
    SslMode? postgresSslMode,
    Uri? minioEndpoint,
    String? minioAccessKey,
    String? minioSecretKey,
    String? minioBucket,
    String? minioRegion,
    String? bistroName,
    String? bistroTimezone,
  }) {
    return ApiConfig(
      port: port ?? this.port,
      postgresHost: postgresHost ?? this.postgresHost,
      postgresPort: postgresPort ?? this.postgresPort,
      postgresDatabase: postgresDatabase ?? this.postgresDatabase,
      postgresUser: postgresUser ?? this.postgresUser,
      postgresPassword: postgresPassword ?? this.postgresPassword,
      postgresSslMode: postgresSslMode ?? this.postgresSslMode,
      minioEndpoint: minioEndpoint ?? this.minioEndpoint,
      minioAccessKey: minioAccessKey ?? this.minioAccessKey,
      minioSecretKey: minioSecretKey ?? this.minioSecretKey,
      minioBucket: minioBucket ?? this.minioBucket,
      minioRegion: minioRegion ?? this.minioRegion,
      bistroName: bistroName ?? this.bistroName,
      bistroTimezone: bistroTimezone ?? this.bistroTimezone,
    );
  }

  static SslMode _parseSslMode(String value) {
    return switch (value.toLowerCase()) {
      'require' => SslMode.require,
      'verifyfull' || 'verify-full' => SslMode.verifyFull,
      _ => SslMode.disable,
    };
  }
}

Pool<void> createPostgresPool(ApiConfig config) {
  return Pool<void>.withEndpoints(
    <Endpoint>[
      Endpoint(
        host: config.postgresHost,
        port: config.postgresPort,
        database: config.postgresDatabase,
        username: config.postgresUser,
        password: config.postgresPassword,
      ),
    ],
    settings: PoolSettings(
      sslMode: config.postgresSslMode,
      timeZone: 'UTC',
      connectTimeout: const Duration(seconds: 5),
      queryTimeout: const Duration(seconds: 10),
    ),
  );
}
