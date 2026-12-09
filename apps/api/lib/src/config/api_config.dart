import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

@immutable
class PostgresConfig {
  const PostgresConfig({
    required this.host,
    required this.port,
    required this.database,
    required this.username,
    required this.password,
    required this.sslMode,
  });

  final String host;
  final int port;
  final String database;
  final String username;
  final String password;
  final SslMode sslMode;

  PostgresConfig copyWith({
    String? host,
    int? port,
    String? database,
    String? username,
    String? password,
    SslMode? sslMode,
  }) {
    return PostgresConfig(
      host: host ?? this.host,
      port: port ?? this.port,
      database: database ?? this.database,
      username: username ?? this.username,
      password: password ?? this.password,
      sslMode: sslMode ?? this.sslMode,
    );
  }
}

@immutable
class ObjectStorageConfig {
  const ObjectStorageConfig({
    required this.endpoint,
    required this.accessKey,
    required this.secretKey,
    required this.bucket,
    required this.region,
  });

  final Uri endpoint;
  final String accessKey;
  final String secretKey;
  final String bucket;
  final String region;

  ObjectStorageConfig copyWith({
    Uri? endpoint,
    String? accessKey,
    String? secretKey,
    String? bucket,
    String? region,
  }) {
    return ObjectStorageConfig(
      endpoint: endpoint ?? this.endpoint,
      accessKey: accessKey ?? this.accessKey,
      secretKey: secretKey ?? this.secretKey,
      bucket: bucket ?? this.bucket,
      region: region ?? this.region,
    );
  }
}

@immutable
class AuthConfig {
  const AuthConfig({
    required this.jwtSecret,
    required this.accessTokenTtl,
    required this.refreshTokenTtl,
    required this.stationPairingCodeTtl,
    required this.actingStaffTokenTtl,
    required this.stationPinMaxFailedAttempts,
    required this.stationPinRateLimitWindow,
    required this.bcryptCost,
    required this.bootstrapAdminName,
    required this.bootstrapAdminEmail,
    required this.bootstrapAdminPassword,
  });

  final String jwtSecret;
  final Duration accessTokenTtl;
  final Duration refreshTokenTtl;
  final Duration stationPairingCodeTtl;
  final Duration actingStaffTokenTtl;
  final int stationPinMaxFailedAttempts;
  final Duration stationPinRateLimitWindow;
  final int bcryptCost;
  final String bootstrapAdminName;
  final String bootstrapAdminEmail;
  final String bootstrapAdminPassword;

  AuthConfig copyWith({
    String? jwtSecret,
    Duration? accessTokenTtl,
    Duration? refreshTokenTtl,
    Duration? stationPairingCodeTtl,
    Duration? actingStaffTokenTtl,
    int? stationPinMaxFailedAttempts,
    Duration? stationPinRateLimitWindow,
    int? bcryptCost,
    String? bootstrapAdminName,
    String? bootstrapAdminEmail,
    String? bootstrapAdminPassword,
  }) {
    return AuthConfig(
      jwtSecret: jwtSecret ?? this.jwtSecret,
      accessTokenTtl: accessTokenTtl ?? this.accessTokenTtl,
      refreshTokenTtl: refreshTokenTtl ?? this.refreshTokenTtl,
      stationPairingCodeTtl:
          stationPairingCodeTtl ?? this.stationPairingCodeTtl,
      actingStaffTokenTtl: actingStaffTokenTtl ?? this.actingStaffTokenTtl,
      stationPinMaxFailedAttempts:
          stationPinMaxFailedAttempts ?? this.stationPinMaxFailedAttempts,
      stationPinRateLimitWindow:
          stationPinRateLimitWindow ?? this.stationPinRateLimitWindow,
      bcryptCost: bcryptCost ?? this.bcryptCost,
      bootstrapAdminName: bootstrapAdminName ?? this.bootstrapAdminName,
      bootstrapAdminEmail: bootstrapAdminEmail ?? this.bootstrapAdminEmail,
      bootstrapAdminPassword:
          bootstrapAdminPassword ?? this.bootstrapAdminPassword,
    );
  }
}

@immutable
class MediaConfig {
  const MediaConfig({
    required this.maxUploadBytes,
  });

  final int maxUploadBytes;

  MediaConfig copyWith({
    int? maxUploadBytes,
  }) {
    return MediaConfig(
      maxUploadBytes: maxUploadBytes ?? this.maxUploadBytes,
    );
  }
}

@immutable
class ApiConfig {
  const ApiConfig({
    required this.port,
    required this.postgres,
    required this.objectStorage,
    required this.auth,
    required this.media,
    required this.bistroName,
    required this.bistroTimezone,
  });

  factory ApiConfig.fromEnvironment(Map<String, String> env) {
    return ApiConfig._fromEnvironment(
      env,
      databaseKey: 'POSTGRES_DB',
      defaultDatabase: 'kitchen_hero',
      bucketKey: 'MINIO_BUCKET',
      defaultBucket: 'kitchen-hero-media',
      defaultBcryptCost: 10,
    );
  }

  factory ApiConfig.forTests(Map<String, String> env) {
    return ApiConfig._fromEnvironment(
      env,
      databaseKey: 'POSTGRES_TEST_DB',
      defaultDatabase: 'kitchen_hero_test',
      bucketKey: 'MINIO_TEST_BUCKET',
      defaultBucket: 'kitchen-hero-media-test',
      defaultBcryptCost: 4,
    );
  }

  factory ApiConfig._fromEnvironment(
    Map<String, String> env, {
    required String databaseKey,
    required String defaultDatabase,
    required String bucketKey,
    required String defaultBucket,
    required int defaultBcryptCost,
  }) {
    String read(String key, String fallback) {
      final value = env[key]?.trim();
      return (value == null || value.isEmpty) ? fallback : value;
    }

    return ApiConfig(
      port: int.parse(read('PORT', read('API_PORT', '8080'))),
      postgres: PostgresConfig(
        host: read('POSTGRES_HOST', 'localhost'),
        port: int.parse(read('POSTGRES_PORT', '5432')),
        database: read(databaseKey, defaultDatabase),
        username: read('POSTGRES_USER', 'kitchen_hero'),
        password: read('POSTGRES_PASSWORD', 'kitchen_hero_dev'),
        sslMode: _parseSslMode(read('POSTGRES_SSL_MODE', 'disable')),
      ),
      objectStorage: ObjectStorageConfig(
        endpoint: Uri.parse(read('MINIO_ENDPOINT', 'http://localhost:9000')),
        accessKey: read(
          'MINIO_ACCESS_KEY',
          read('MINIO_ROOT_USER', 'kitchen_hero_minio'),
        ),
        secretKey: read(
          'MINIO_SECRET_KEY',
          read('MINIO_ROOT_PASSWORD', 'kitchen_hero_minio_dev'),
        ),
        bucket: read(bucketKey, defaultBucket),
        region: read('MINIO_REGION', 'us-east-1'),
      ),
      auth: AuthConfig(
        jwtSecret: read(
          'AUTH_JWT_SECRET',
          'kitchen-hero-dev-jwt-secret-change-in-production',
        ),
        accessTokenTtl: Duration(
          seconds: int.parse(read('AUTH_ACCESS_TOKEN_TTL_SECONDS', '900')),
        ),
        refreshTokenTtl: Duration(
          seconds: int.parse(
            read('AUTH_REFRESH_TOKEN_TTL_SECONDS', '2592000'),
          ),
        ),
        stationPairingCodeTtl: Duration(
          seconds: int.parse(
            read('STATION_PAIRING_CODE_TTL_SECONDS', '900'),
          ),
        ),
        actingStaffTokenTtl: Duration(
          seconds: int.parse(
            read('ACTING_STAFF_TOKEN_TTL_SECONDS', '900'),
          ),
        ),
        stationPinMaxFailedAttempts: int.parse(
          read('STATION_PIN_MAX_FAILED_ATTEMPTS', '5'),
        ),
        stationPinRateLimitWindow: Duration(
          seconds: int.parse(
            read('STATION_PIN_RATE_LIMIT_WINDOW_SECONDS', '300'),
          ),
        ),
        bcryptCost: int.parse(
          read('AUTH_BCRYPT_COST', '$defaultBcryptCost'),
        ),
        bootstrapAdminName: read('BOOTSTRAP_ADMIN_NAME', 'Bistro Admin'),
        bootstrapAdminEmail:
            read('BOOTSTRAP_ADMIN_EMAIL', 'admin@shellysbistro.local'),
        bootstrapAdminPassword:
            read('BOOTSTRAP_ADMIN_PASSWORD', 'admin-dev-password'),
      ),
      media: MediaConfig(
        maxUploadBytes: int.parse(
          read('MEDIA_MAX_UPLOAD_BYTES', '$defaultMediaMaxBytes'),
        ),
      ),
      bistroName: read('BISTRO_NAME', "Shelly's Indigenous Bistro"),
      bistroTimezone: read('BISTRO_TIMEZONE', 'America/Winnipeg'),
    );
  }

  final int port;
  final PostgresConfig postgres;
  final ObjectStorageConfig objectStorage;
  final AuthConfig auth;
  final MediaConfig media;
  final String bistroName;
  final String bistroTimezone;

  ApiConfig copyWith({
    int? port,
    PostgresConfig? postgres,
    ObjectStorageConfig? objectStorage,
    AuthConfig? auth,
    MediaConfig? media,
    String? bistroName,
    String? bistroTimezone,
  }) {
    return ApiConfig(
      port: port ?? this.port,
      postgres: postgres ?? this.postgres,
      objectStorage: objectStorage ?? this.objectStorage,
      auth: auth ?? this.auth,
      media: media ?? this.media,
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

Pool<void> createPostgresPool(PostgresConfig config) {
  return Pool<void>.withEndpoints(
    <Endpoint>[
      Endpoint(
        host: config.host,
        port: config.port,
        database: config.database,
        username: config.username,
        password: config.password,
      ),
    ],
    settings: PoolSettings(
      sslMode: config.sslMode,
      timeZone: 'UTC',
      connectTimeout: const Duration(seconds: 5),
      queryTimeout: const Duration(seconds: 10),
    ),
  );
}
