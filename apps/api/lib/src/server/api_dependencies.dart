import 'dart:io';

import 'package:kitchen_hero_api/src/auth/auth_bootstrap_service.dart';
import 'package:kitchen_hero_api/src/auth/auth_service.dart';
import 'package:kitchen_hero_api/src/auth/jwt_token_service.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/catering/catering_order_service.dart';
import 'package:kitchen_hero_api/src/catering/menu_catalog_service.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_run_scheduler.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_run_service.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_template_service.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/config/api_config.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/database/migration_runner.dart';
import 'package:kitchen_hero_api/src/fleet/condition_report_service.dart';
import 'package:kitchen_hero_api/src/fleet/vehicle_service.dart';
import 'package:kitchen_hero_api/src/health/health_service.dart';
import 'package:kitchen_hero_api/src/http/idempotency_service.dart';
import 'package:kitchen_hero_api/src/media/media_service.dart';
import 'package:kitchen_hero_api/src/operations/history_service.dart';
import 'package:kitchen_hero_api/src/operations/operations_dashboard_service.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_api/src/realtime/websocket_event_hub.dart';
import 'package:kitchen_hero_api/src/staff/staff_service.dart';
import 'package:kitchen_hero_api/src/stations/station_service.dart';
import 'package:kitchen_hero_api/src/storage/object_storage_client.dart';
import 'package:kitchen_hero_api/src/trips/trip_service.dart';
import 'package:postgres/postgres.dart';

class ApiDependencies {
  ApiDependencies._({
    required this.config,
    required this.clock,
    required this.pool,
    required this.migrationRunner,
    required this.bistroSettingsStore,
    required this.passwordHasher,
    required this.jwtTokenService,
    required this.tokenGenerator,
    required this.authBootstrapService,
    required this.staffService,
    required this.stationService,
    required this.authService,
    required this.checklistTemplateService,
    required this.checklistRunService,
    required this.checklistRunScheduler,
    required this.menuCatalogService,
    required this.cateringOrderService,
    required this.vehicleService,
    required this.conditionReportService,
    required this.tripService,
    required this.operationsDashboardService,
    required this.historyService,
    required this.idempotencyService,
    required this.objectStorage,
    required this.mediaService,
    required this.healthService,
    required this.eventHub,
  });

  final ApiConfig config;
  final Clock clock;
  final Pool<void> pool;
  final MigrationRunner migrationRunner;
  final BistroSettingsStore bistroSettingsStore;
  final PasswordHasher passwordHasher;
  final JwtTokenService jwtTokenService;
  final OpaqueTokenGenerator tokenGenerator;
  final AuthBootstrapService authBootstrapService;
  final StaffService staffService;
  final StationService stationService;
  final AuthService authService;
  final ChecklistTemplateService checklistTemplateService;
  final ChecklistRunService checklistRunService;
  final ChecklistRunScheduler checklistRunScheduler;
  final MenuCatalogService menuCatalogService;
  final CateringOrderService cateringOrderService;
  final VehicleService vehicleService;
  final ConditionReportService conditionReportService;
  final TripService tripService;
  final OperationsDashboardService operationsDashboardService;
  final HistoryService historyService;
  final IdempotencyService idempotencyService;
  final ObjectStorageClient objectStorage;
  final MediaService mediaService;
  final HealthService healthService;
  final WebSocketEventHub eventHub;

  EventBroadcaster get eventBroadcaster => eventHub;

  static Future<ApiDependencies> bootstrap(
    ApiConfig config, {
    Clock? clock,
    Directory? migrationsDirectory,
    bool skipDatabaseBootstrap = false,
    bool startBackgroundScheduler = false,
    Duration schedulerInterval = const Duration(seconds: 60),
  }) async {
    final resolvedClock = clock ?? systemClock;
    final pool = createPostgresPool(config.postgres);
    final resolvedMigrationsDir =
        migrationsDirectory ?? resolveDefaultMigrationsDirectory();
    final migrationRunner = MigrationRunner(
      migrationsDirectory: resolvedMigrationsDir,
      clock: resolvedClock,
    );
    final bistroSettingsStore = BistroSettingsStore(
      pool: pool,
      clock: resolvedClock,
    );
    final passwordHasher = PasswordHasher(cost: config.auth.bcryptCost);
    final jwtTokenService = JwtTokenService(
      secret: config.auth.jwtSecret,
      accessTokenTtl: config.auth.accessTokenTtl,
      actingStaffTokenTtl: config.auth.actingStaffTokenTtl,
      clock: resolvedClock,
    );
    final tokenGenerator = OpaqueTokenGenerator();
    final eventHub = WebSocketEventHub(
      tokenGenerator: tokenGenerator,
      clock: resolvedClock,
    );
    final authBootstrapService = AuthBootstrapService(
      pool: pool,
      passwordHasher: passwordHasher,
      clock: resolvedClock,
    );
    final staffService = StaffService(
      pool: pool,
      passwordHasher: passwordHasher,
      onStaffSessionRevoked: eventHub.disconnectStaffMember,
      clock: resolvedClock,
    );
    final stationService = StationService(
      pool: pool,
      tokenGenerator: tokenGenerator,
      passwordHasher: passwordHasher,
      jwtTokenService: jwtTokenService,
      pairingCodeTtl: config.auth.stationPairingCodeTtl,
      pinMaxFailedAttempts: config.auth.stationPinMaxFailedAttempts,
      pinRateLimitWindow: config.auth.stationPinRateLimitWindow,
      onStationRevoked: eventHub.disconnectStation,
      clock: resolvedClock,
    );
    final authService = AuthService(
      pool: pool,
      passwordHasher: passwordHasher,
      jwtTokenService: jwtTokenService,
      tokenGenerator: tokenGenerator,
      refreshTokenTtl: config.auth.refreshTokenTtl,
      stationService: stationService,
      clock: resolvedClock,
    );
    final checklistRunService = ChecklistRunService(
      pool: pool,
      eventBroadcaster: eventHub,
      clock: resolvedClock,
    );
    final checklistRunScheduler = ChecklistRunScheduler(
      runService: checklistRunService,
      interval: schedulerInterval,
    );
    final checklistTemplateService = ChecklistTemplateService(
      pool: pool,
      onTemplateActivated:
          checklistRunService.generateScheduledRunForTemplateIfEligible,
      clock: resolvedClock,
    );
    final menuCatalogService = MenuCatalogService(
      pool: pool,
      clock: resolvedClock,
    );
    final cateringOrderService = CateringOrderService(
      pool: pool,
      eventBroadcaster: eventHub,
      clock: resolvedClock,
    );
    final vehicleService = VehicleService(
      pool: pool,
      eventBroadcaster: eventHub,
      clock: resolvedClock,
    );
    final conditionReportService = ConditionReportService(
      pool: pool,
      eventBroadcaster: eventHub,
      clock: resolvedClock,
    );
    final tripService = TripService(
      pool: pool,
      eventBroadcaster: eventHub,
      clock: resolvedClock,
    );
    final operationsDashboardService = OperationsDashboardService(
      pool: pool,
      checklistRunService: checklistRunService,
      clock: resolvedClock,
    );
    final historyService = HistoryService(
      pool: pool,
      clock: resolvedClock,
    );
    final idempotencyService = IdempotencyService(
      pool: pool,
      clock: resolvedClock,
    );
    final objectStorage = ObjectStorageClient.fromConfig(config.objectStorage);
    final mediaService = MediaService(
      pool: pool,
      objectStorage: objectStorage,
      tokenGenerator: tokenGenerator,
      maxUploadBytes: config.media.maxUploadBytes,
      clock: resolvedClock,
    );
    final healthService = HealthService(
      pool: pool,
      bistroSettingsStore: bistroSettingsStore,
      objectStorage: objectStorage,
      clock: resolvedClock,
    );

    if (!skipDatabaseBootstrap) {
      await migrationRunner.run(pool);
      await bistroSettingsStore.ensureConfigured(
        bistroName: config.bistroName,
        bistroTimezone: config.bistroTimezone,
      );
      await authBootstrapService.ensureBootstrapped(
        adminName: config.auth.bootstrapAdminName,
        adminEmail: config.auth.bootstrapAdminEmail,
        adminPassword: config.auth.bootstrapAdminPassword,
      );
    }

    if (startBackgroundScheduler && !skipDatabaseBootstrap) {
      checklistRunScheduler.start();
    }

    return ApiDependencies._(
      config: config,
      clock: resolvedClock,
      pool: pool,
      migrationRunner: migrationRunner,
      bistroSettingsStore: bistroSettingsStore,
      passwordHasher: passwordHasher,
      jwtTokenService: jwtTokenService,
      tokenGenerator: tokenGenerator,
      authBootstrapService: authBootstrapService,
      staffService: staffService,
      stationService: stationService,
      authService: authService,
      checklistTemplateService: checklistTemplateService,
      checklistRunService: checklistRunService,
      checklistRunScheduler: checklistRunScheduler,
      menuCatalogService: menuCatalogService,
      cateringOrderService: cateringOrderService,
      vehicleService: vehicleService,
      conditionReportService: conditionReportService,
      tripService: tripService,
      operationsDashboardService: operationsDashboardService,
      historyService: historyService,
      idempotencyService: idempotencyService,
      objectStorage: objectStorage,
      mediaService: mediaService,
      healthService: healthService,
      eventHub: eventHub,
    );
  }

  static Directory resolveDefaultMigrationsDirectory() {
    final candidates = <Directory>[
      Directory('migrations'),
      Directory('apps/api/migrations'),
      Directory('/app/migrations'),
    ];
    for (final candidate in candidates) {
      if (candidate.existsSync()) {
        return candidate;
      }
    }
    return Directory('migrations');
  }

  Future<void> dispose() async {
    await checklistRunScheduler.stop();
    await eventHub.closeAll();
    objectStorage.close();
    await pool.close();
  }
}
