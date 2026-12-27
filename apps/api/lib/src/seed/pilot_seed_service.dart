import 'dart:io';

import 'package:kitchen_hero_api/src/auth/auth_bootstrap_service.dart';
import 'package:kitchen_hero_api/src/auth/jwt_token_service.dart';
import 'package:kitchen_hero_api/src/auth/opaque_token_generator.dart';
import 'package:kitchen_hero_api/src/auth/password_hasher.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/catering/menu_catalog_service.dart';
import 'package:kitchen_hero_api/src/checklists/checklist_template_service.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/config/api_config.dart';
import 'package:kitchen_hero_api/src/database/bistro_settings_store.dart';
import 'package:kitchen_hero_api/src/database/migration_runner.dart';
import 'package:kitchen_hero_api/src/fleet/vehicle_service.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_api/src/stations/station_service.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:meta/meta.dart';
import 'package:postgres/postgres.dart';

/// Summary of records created or preserved by [PilotSeedService.run].
@immutable
class PilotSeedResult {
  const PilotSeedResult({
    required this.appliedMigrationCount,
    required this.bistroName,
    required this.bistroTimezone,
    required this.stationsCreated,
    required this.stationsExisting,
    required this.templatesCreated,
    required this.templatesExisting,
    required this.menuItemsCreated,
    required this.menuItemsExisting,
    required this.vehiclesCreated,
    required this.vehiclesExisting,
  });

  final int appliedMigrationCount;
  final String bistroName;
  final String bistroTimezone;
  final int stationsCreated;
  final int stationsExisting;
  final int templatesCreated;
  final int templatesExisting;
  final int menuItemsCreated;
  final int menuItemsExisting;
  final int vehiclesCreated;
  final int vehiclesExisting;
}

class _NoopEventBroadcaster implements EventBroadcaster {
  const _NoopEventBroadcaster();

  @override
  void broadcast(RealtimeEventEnvelope event) {}

  @override
  RealtimeEventEnvelope publish({
    required EventTopic topic,
    required String eventType,
    required Map<String, Object?> payload,
    String? id,
    DateTime? timestampUtc,
  }) {
    return RealtimeEventEnvelope(
      id: id ?? 'noop',
      topic: topic,
      eventType: eventType,
      timestampUtc: (timestampUtc ?? DateTime.now()).toUtc(),
      payload: payload,
    );
  }
}

/// Idempotent pilot environment initializer for The Restaurant.
///
/// Runs forward PostgreSQL migrations, ensures bistro settings and the
/// environment-configured bootstrap **Admin** exist, and seeds starter
/// **Stations**, **Checklist Templates**, **Menu Items** & **Pack Rules**, and
/// an initial **Vehicle** without committing or creating any real **Staff
/// Member** passwords or PINs.
class PilotSeedService {
  PilotSeedService({
    required Pool<void> pool,
    required ApiConfig config,
    Directory? migrationsDirectory,
    Clock? clock,
  })  : _pool = pool,
        _config = config,
        _migrationsDirectory = migrationsDirectory ??
            ApiDependencies.resolveDefaultMigrationsDirectory(),
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final ApiConfig _config;
  final Directory _migrationsDirectory;
  final Clock _clock;

  Future<PilotSeedResult> run() async {
    final runner = MigrationRunner(migrationsDirectory: _migrationsDirectory);
    final migrationResult = await runner.run(_pool);

    final settings = await BistroSettingsStore(pool: _pool).ensureConfigured(
      bistroName: _config.bistroName,
      bistroTimezone: _config.bistroTimezone,
    );

    final passwordHasher = PasswordHasher(cost: _config.auth.bcryptCost);
    await AuthBootstrapService(
      pool: _pool,
      passwordHasher: passwordHasher,
      clock: _clock,
    ).ensureBootstrapped(
      adminName: _config.auth.bootstrapAdminName,
      adminEmail: _config.auth.bootstrapAdminEmail,
      adminPassword: _config.auth.bootstrapAdminPassword,
    );

    final adminProfile = await _loadBootstrapAdmin();
    final adminPrincipal = IndividualPrincipal(staffMember: adminProfile);

    final stationService = StationService(
      pool: _pool,
      tokenGenerator: OpaqueTokenGenerator(),
      passwordHasher: passwordHasher,
      jwtTokenService: JwtTokenService(
        secret: _config.auth.jwtSecret,
        accessTokenTtl: _config.auth.accessTokenTtl,
        clock: _clock,
      ),
      pairingCodeTtl: _config.auth.stationPairingCodeTtl,
      clock: _clock,
    );
    final templateService = ChecklistTemplateService(
      pool: _pool,
      clock: _clock,
    );
    final menuCatalogService = MenuCatalogService(
      pool: _pool,
      clock: _clock,
    );
    final vehicleService = VehicleService(
      pool: _pool,
      eventBroadcaster: const _NoopEventBroadcaster(),
      clock: _clock,
    );

    // 1. Starter Stations
    final existingStations = await stationService.listStations();
    final stationsByName = <String, StationSummary>{
      for (final station in existingStations)
        station.name.toLowerCase(): station,
    };

    var stationsCreated = 0;
    var stationsExisting = 0;
    for (final spec in _starterStations) {
      final key = spec.name.toLowerCase();
      if (stationsByName.containsKey(key)) {
        stationsExisting += 1;
      } else {
        final created = await stationService.createStation(spec);
        stationsByName[key] = created;
        stationsCreated += 1;
      }
    }

    final mainKitchenId = stationsByName['main kitchen']!.id;
    final packagingStationId = stationsByName['packaging station']!.id;

    // 2. Starter Checklist Templates
    final existingTemplates = await templateService.listTemplates(
      principal: adminPrincipal,
      includeInactive: true,
    );
    final existingTemplateTitles = existingTemplates
        .map((template) => template.title.toLowerCase())
        .toSet();

    var templatesCreated = 0;
    var templatesExisting = 0;
    for (final templateRequest in _starterTemplates(
      mainKitchenId: mainKitchenId,
      packagingStationId: packagingStationId,
    )) {
      if (existingTemplateTitles
          .contains(templateRequest.title.toLowerCase())) {
        templatesExisting += 1;
      } else {
        await templateService.createTemplate(
          actorStaffMemberId: adminProfile.id,
          request: templateRequest,
        );
        existingTemplateTitles.add(templateRequest.title.toLowerCase());
        templatesCreated += 1;
      }
    }

    // 3. Starter Menu Items & Pack Rules
    final existingMenuItems = await menuCatalogService.listMenuItems(
      includeInactive: true,
    );
    final existingMenuNames =
        existingMenuItems.map((item) => item.name.toLowerCase()).toSet();

    var menuItemsCreated = 0;
    var menuItemsExisting = 0;
    for (final menuRequest in _starterMenuItems) {
      if (existingMenuNames.contains(menuRequest.name.toLowerCase())) {
        menuItemsExisting += 1;
      } else {
        await menuCatalogService.createMenuItem(
          actorStaffMemberId: adminProfile.id,
          request: menuRequest,
        );
        existingMenuNames.add(menuRequest.name.toLowerCase());
        menuItemsCreated += 1;
      }
    }

    // 4. Initial Vehicle
    final existingVehicles = await vehicleService.listVehicles(
      includeInactive: true,
    );
    final existingVehicleNames =
        existingVehicles.map((vehicle) => vehicle.name.toLowerCase()).toSet();

    var vehiclesCreated = 0;
    var vehiclesExisting = 0;
    for (final vehicleRequest in _starterVehicles) {
      if (existingVehicleNames.contains(vehicleRequest.name.toLowerCase())) {
        vehiclesExisting += 1;
      } else {
        await vehicleService.createVehicle(
          actorStaffMemberId: adminProfile.id,
          request: vehicleRequest,
        );
        existingVehicleNames.add(vehicleRequest.name.toLowerCase());
        vehiclesCreated += 1;
      }
    }

    return PilotSeedResult(
      appliedMigrationCount: migrationResult.appliedVersions.length,
      bistroName: settings.bistroName,
      bistroTimezone: settings.bistroTimezone,
      stationsCreated: stationsCreated,
      stationsExisting: stationsExisting,
      templatesCreated: templatesCreated,
      templatesExisting: templatesExisting,
      menuItemsCreated: menuItemsCreated,
      menuItemsExisting: menuItemsExisting,
      vehiclesCreated: vehiclesCreated,
      vehiclesExisting: vehiclesExisting,
    );
  }

  Future<StaffMemberProfile> _loadBootstrapAdmin() async {
    final normalizedEmail =
        _config.auth.bootstrapAdminEmail.trim().toLowerCase();
    final rows = await _pool.execute(
      Sql.named('''
        SELECT id, display_name, email, is_active
        FROM staff_members
        WHERE LOWER(email) = @email
        LIMIT 1
      '''),
      parameters: <String, Object?>{'email': normalizedEmail},
    );
    final row = rows.single;
    return StaffMemberProfile(
      id: row[0]! as String,
      displayName: row[1]! as String,
      email: row[2] as String?,
      roles: const <StaffRole>[StaffRole.admin],
      isActive: row[3]! as bool,
    );
  }
}

const List<CreateStationRequest> _starterStations = <CreateStationRequest>[
  CreateStationRequest(
    name: 'Main Kitchen',
    defaultView: StationDefaultView.kitchen,
  ),
  CreateStationRequest(
    name: 'Packaging Station',
    defaultView: StationDefaultView.packaging,
  ),
];

List<CreateChecklistTemplateRequest> _starterTemplates({
  required String mainKitchenId,
  required String packagingStationId,
}) {
  return <CreateChecklistTemplateRequest>[
    CreateChecklistTemplateRequest(
      title: 'Opening Checklist',
      description: 'Daily kitchen opening safety and line readiness checks.',
      assignedRoles: const <StaffRole>[StaffRole.cook],
      defaultStationId: mainKitchenId,
      scheduleType: ChecklistScheduleType.daily,
      openTime: '06:00',
      dueTime: '08:30',
      items: const <ChecklistTemplateItemInput>[
        ChecklistTemplateItemInput(
          label: 'Walk-in cooler morning temperature',
          itemType: ChecklistItemType.measurement,
          measurementUnit: '°C',
          minValue: 0,
          maxValue: 4,
        ),
        ChecklistTemplateItemInput(
          label: 'Sanitize prep tables and cutting boards',
          itemType: ChecklistItemType.checkbox,
        ),
        ChecklistTemplateItemInput(
          label: 'Verify ovens and hot-holding units preheating',
          itemType: ChecklistItemType.checkbox,
        ),
      ],
    ),
    CreateChecklistTemplateRequest(
      title: 'Mid-Day Temp Log',
      description: 'Mid-day cold and hot holding temperature verification.',
      assignedRoles: const <StaffRole>[StaffRole.cook],
      defaultStationId: mainKitchenId,
      scheduleType: ChecklistScheduleType.daily,
      openTime: '11:00',
      dueTime: '13:30',
      items: const <ChecklistTemplateItemInput>[
        ChecklistTemplateItemInput(
          label: 'Walk-in cooler temperature',
          itemType: ChecklistItemType.measurement,
          measurementUnit: '°C',
          minValue: 0,
          maxValue: 4,
          photoRequirement: ChecklistPhotoRequirement.optional,
        ),
        ChecklistTemplateItemInput(
          label: 'Prep line reach-in fridge temperature',
          itemType: ChecklistItemType.measurement,
          measurementUnit: '°C',
          minValue: 0,
          maxValue: 4,
        ),
        ChecklistTemplateItemInput(
          label: 'Hot holding cabinet temperature',
          itemType: ChecklistItemType.measurement,
          measurementUnit: '°C',
          minValue: 60,
          maxValue: 85,
        ),
      ],
    ),
    CreateChecklistTemplateRequest(
      title: 'Closing Checklist',
      description: 'End-of-day sanitation, cold storage, and lock-up checks.',
      assignedRoles: const <StaffRole>[StaffRole.cook, StaffRole.packager],
      defaultStationId: packagingStationId,
      scheduleType: ChecklistScheduleType.daily,
      openTime: '19:00',
      dueTime: '21:30',
      items: const <ChecklistTemplateItemInput>[
        ChecklistTemplateItemInput(
          label: 'Label, date, and cover all stored cold prep',
          itemType: ChecklistItemType.checkbox,
        ),
        ChecklistTemplateItemInput(
          label: 'Sanitize packaging counter and digital scale',
          itemType: ChecklistItemType.checkbox,
        ),
        ChecklistTemplateItemInput(
          label: 'Confirm coolers sealed and cooking equipment shut off',
          itemType: ChecklistItemType.checkbox,
        ),
      ],
    ),
  ];
}

const List<CreateMenuItemRequest> _starterMenuItems = <CreateMenuItemRequest>[
  CreateMenuItemRequest(
    name: 'Artisan Sandwich Platter',
    skuOrInvoiceCode: 'CAT-SAND-01',
    category: 'Entrees',
    defaultColdLeadMinutes: 30,
    packRules: <PackRuleInput>[
      PackRuleInput(
        componentName: 'Napkin & Cutlery Roll',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'roll',
        labelTemplate: 'Cutlery Roll',
      ),
      PackRuleInput(
        componentName: 'Assorted Sandwiches',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'platter',
        labelTemplate: 'Artisan Sandwich Platter — Keep Refrigerated',
      ),
      PackRuleInput(
        componentName: 'Serving Tongs',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.ratio,
        quantity: 1,
        ratioDivisor: 2,
        unitLabel: 'tongs',
      ),
    ],
  ),
  CreateMenuItemRequest(
    name: 'Braised Short Rib Hot Pan',
    skuOrInvoiceCode: 'CAT-HOT-01',
    category: 'Hot Entrees',
    defaultHotLeadMinutes: 45,
    packRules: <PackRuleInput>[
      PackRuleInput(
        componentName: 'Braised Short Rib Full Pan',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'pan',
        labelTemplate: 'Braised Short Rib — Keep Hot',
      ),
      PackRuleInput(
        componentName: 'Chafing Fuel Canister',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 2,
        unitLabel: 'canister',
      ),
      PackRuleInput(
        componentName: 'Serving Ladle',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.fixed,
        quantity: 1,
        unitLabel: 'ladle',
      ),
    ],
  ),
  CreateMenuItemRequest(
    name: 'Seasonal Garden Salad Bowl',
    skuOrInvoiceCode: 'CAT-SALAD-01',
    category: 'Sides',
    defaultColdLeadMinutes: 20,
    packRules: <PackRuleInput>[
      PackRuleInput(
        componentName: 'Garden Salad Bowl',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'bowl',
        labelTemplate: 'Seasonal Garden Salad — Keep Refrigerated',
      ),
      PackRuleInput(
        componentName: 'House Vinaigrette Dressing',
        zone: PackZone.cold,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.weightPerUnit,
        weightPerUnit: 120,
        unitLabel: 'g',
        labelTemplate: 'House Vinaigrette',
      ),
      PackRuleInput(
        componentName: 'Salad Serving Spoon Set',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.ratio,
        quantity: 1,
        ratioDivisor: 2,
        unitLabel: 'set',
      ),
    ],
  ),
];

const List<CreateVehicleRequest> _starterVehicles = <CreateVehicleRequest>[
  CreateVehicleRequest(
    name: 'Catering Van #1',
    licensePlate: 'TR-CATER-1',
    currentOdometer: 12450,
  ),
];
