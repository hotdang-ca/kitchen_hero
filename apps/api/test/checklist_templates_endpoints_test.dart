import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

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

Future<AuthSession> _insertAndLoginStaff(
  ApiTestHarness harness, {
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
}) async {
  final now = harness.clock.nowUtc();
  final hash = harness.dependencies.passwordHasher.hash(password);
  final inserted = await harness.dependencies.pool.execute(
    Sql.named('''
      INSERT INTO staff_members (
        display_name,
        email,
        password_hash,
        is_active,
        created_at,
        updated_at
      )
      VALUES (
        @displayName,
        @email,
        @passwordHash,
        TRUE,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': email.toLowerCase(),
      'passwordHash': hash,
      'createdAt': now,
      'updatedAt': now,
    },
  );
  final staffId = inserted.first[0]! as String;
  for (final role in roles) {
    await harness.dependencies.pool.execute(
      Sql.named('''
        INSERT INTO staff_member_roles (staff_member_id, role_name, assigned_at)
        VALUES (@staffMemberId, @roleName, @assignedAt)
      '''),
      parameters: <String, Object?>{
        'staffMemberId': staffId,
        'roleName': role.wireValue,
        'assignedAt': now,
      },
    );
  }

  final resp = await harness.httpClient.post(
    harness.uri('/api/v1/auth/login'),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(resp.statusCode, HttpStatus.ok);
  return AuthSession.fromJson(jsonDecode(resp.body) as Map<String, Object?>);
}

Future<StationSession> _createAndPairStation(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
  required StationDefaultView defaultView,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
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
    headers: <String, String>{'authorization': 'Bearer $adminToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok);
  final code = StationPairingCode.fromJson(
    jsonDecode(codeResp.body) as Map<String, Object?>,
  );

  final pairResp = await harness.httpClient.post(
    harness.uri('/api/v1/stations/pair'),
    headers: const <String, String>{'content-type': 'application/json'},
    body:
        jsonEncode(PairStationRequest(pairingCode: code.pairingCode).toJson()),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

void main() {
  group(
    'Checklist Templates Schema, Versioning & RBAC '
    '(Seam 1: live HTTP + Postgres)',
    () {
      late ApiTestHarness harness;

      setUpAll(() async {
        harness = await ApiTestHarness.start(
          initialTimeUtc: DateTime.utc(2026, 12, 9, 14),
        );
      });

      tearDownAll(() async {
        await harness.dispose();
      });

      setUp(() async {
        harness.clock.set(DateTime.utc(2026, 12, 9, 14));
        await harness.resetState();
      });

      test(
        'Admin creates templates across all schedule types with checkbox and '
        'one-/two-sided measurement items and retrieves them cleanly',
        () async {
          final admin = await _loginAdmin(harness);
          final kitchenStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );

          final createResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin.accessToken}',
            },
            body: jsonEncode(
              CreateChecklistTemplateRequest(
                title: '  Opening Kitchen  ',
                description: '  Pre-service food safety checks.  ',
                assignedRoles: const <StaffRole>[
                  StaffRole.cook,
                  StaffRole.cook,
                  StaffRole.manager,
                ],
                defaultStationId: kitchenStation.station.id,
                scheduleType: ChecklistScheduleType.weekly,
                openTime: '06:30',
                dueTime: '09:00',
                weeklyDays: const <int>[5, 1, 3, 1],
                items: const <ChecklistTemplateItemInput>[
                  ChecklistTemplateItemInput(
                    label: 'Sanitize prep tables',
                    itemType: ChecklistItemType.checkbox,
                    photoRequirement: ChecklistPhotoRequirement.optional,
                  ),
                  ChecklistTemplateItemInput(
                    label: 'Walk-in cooler temp',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: '°C',
                    minValue: 0,
                    maxValue: 4,
                    photoRequirement: ChecklistPhotoRequirement.required,
                  ),
                  ChecklistTemplateItemInput(
                    label: 'Hot holding soup temp',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: '°C',
                    minValue: 60,
                  ),
                  ChecklistTemplateItemInput(
                    label: 'Freezer temp',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: '°C',
                    maxValue: -18,
                    isRequired: false,
                  ),
                ],
              ).toJson(),
            ),
          );

          expect(createResp.statusCode, HttpStatus.created);
          final created = ChecklistTemplate.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );
          expect(created.title, 'Opening Kitchen');
          expect(created.description, 'Pre-service food safety checks.');
          expect(
            created.assignedRoles,
            equals(const <StaffRole>[StaffRole.manager, StaffRole.cook]),
          );
          expect(created.defaultStationId, kitchenStation.station.id);
          expect(created.defaultStationName, 'Main Kitchen');
          expect(created.scheduleType, ChecklistScheduleType.weekly);
          expect(created.openTime, '06:30');
          expect(created.dueTime, '09:00');
          expect(created.weeklyDays, equals(const <int>[1, 3, 5]));
          expect(created.version, 1);
          expect(created.isActive, isTrue);
          expect(created.items, hasLength(4));
          expect(created.items[0].sortOrder, 0);
          expect(created.items[0].itemType, ChecklistItemType.checkbox);
          expect(
            created.items[0].photoRequirement,
            ChecklistPhotoRequirement.optional,
          );
          expect(created.items[1].sortOrder, 1);
          expect(created.items[1].minValue, 0);
          expect(created.items[1].maxValue, 4);
          expect(
            created.items[1].photoRequirement,
            ChecklistPhotoRequirement.required,
          );
          expect(created.items[2].minValue, 60);
          expect(created.items[2].maxValue, isNull);
          expect(created.items[3].minValue, isNull);
          expect(created.items[3].maxValue, -18);
          expect(created.items[3].isRequired, isFalse);

          // Also create an ad_hoc template without default station.
          final adHocResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin.accessToken}',
            },
            body: jsonEncode(
              const CreateChecklistTemplateRequest(
                title: 'Sanitation Spot Check',
                assignedRoles: <StaffRole>[StaffRole.packager],
                scheduleType: ChecklistScheduleType.adHoc,
                items: <ChecklistTemplateItemInput>[
                  ChecklistTemplateItemInput(
                    label: 'Wipe packaging scale',
                    itemType: ChecklistItemType.checkbox,
                  ),
                ],
              ).toJson(),
            ),
          );
          expect(adHocResp.statusCode, HttpStatus.created);
          final adHoc = ChecklistTemplate.fromJson(
            jsonDecode(adHocResp.body) as Map<String, Object?>,
          );
          expect(adHoc.scheduleType, ChecklistScheduleType.adHoc);
          expect(adHoc.openTime, isNull);
          expect(adHoc.dueTime, isNull);
          expect(adHoc.weeklyDays, isNull);
          expect(adHoc.defaultStationId, isNull);

          // Fetch by ID returns the exact persisted template.
          final getResp = await harness.httpClient.get(
            harness.uri(checklistTemplatePath(created.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(getResp.statusCode, HttpStatus.ok);
          expect(
            ChecklistTemplate.fromJson(
              jsonDecode(getResp.body) as Map<String, Object?>,
            ),
            equals(created),
          );
        },
      );

      test(
        'rejects invalid schedule configurations, measurement bounds, '
        'checkbox measurement fields, missing roles/items, and unknown Station',
        () async {
          final admin = await _loginAdmin(harness);

          Future<void> expectValidationError(
            Map<String, Object?> payload,
          ) async {
            final resp = await harness.httpClient.post(
              harness.uri(checklistTemplatesPath),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${admin.accessToken}',
              },
              body: jsonEncode(payload),
            );
            expect(resp.statusCode, HttpStatus.badRequest);
            final error = ApiErrorEnvelope.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            ).error;
            expect(error.code, ApiErrorCodes.validationError);
          }

          final validItem = const ChecklistTemplateItemInput(
            label: 'Check line',
            itemType: ChecklistItemType.checkbox,
          ).toJson();

          // Empty title.
          await expectValidationError(<String, Object?>{
            'title': '   ',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[validItem],
          });

          // Empty roles.
          await expectValidationError(<String, Object?>{
            'title': 'No Roles',
            'assignedRoles': <String>[],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[validItem],
          });

          // Unknown default station UUID.
          await expectValidationError(<String, Object?>{
            'title': 'Unknown Station',
            'assignedRoles': <String>['cook'],
            'defaultStationId': '99999999-9999-4999-8999-999999999999',
            'scheduleType': 'ad_hoc',
            'items': <Object?>[validItem],
          });

          // ad_hoc with times.
          await expectValidationError(<String, Object?>{
            'title': 'Ad-hoc with time',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'openTime': '07:00',
            'dueTime': '09:00',
            'items': <Object?>[validItem],
          });

          // daily with openTime >= dueTime.
          await expectValidationError(<String, Object?>{
            'title': 'Reversed times',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'daily',
            'openTime': '11:00',
            'dueTime': '09:00',
            'items': <Object?>[validItem],
          });

          // weekly with out-of-range weekday.
          await expectValidationError(<String, Object?>{
            'title': 'Bad weekday',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'weekly',
            'openTime': '07:00',
            'dueTime': '09:00',
            'weeklyDays': <int>[1, 8],
            'items': <Object?>[validItem],
          });

          // Empty items.
          await expectValidationError(<String, Object?>{
            'title': 'Empty items',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[],
          });

          // Checkbox with measurement unit.
          await expectValidationError(<String, Object?>{
            'title': 'Checkbox with unit',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[
              <String, Object?>{
                'label': 'Wipe table',
                'itemType': 'checkbox',
                'measurementUnit': '°C',
              },
            ],
          });

          // Measurement without unit.
          await expectValidationError(<String, Object?>{
            'title': 'Measurement missing unit',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[
              <String, Object?>{
                'label': 'Cooler temp',
                'itemType': 'measurement',
                'minValue': 0,
                'maxValue': 4,
              },
            ],
          });

          // Measurement with minValue > maxValue.
          await expectValidationError(<String, Object?>{
            'title': 'Measurement inverted bounds',
            'assignedRoles': <String>['cook'],
            'scheduleType': 'ad_hoc',
            'items': <Object?>[
              <String, Object?>{
                'label': 'Cooler temp',
                'itemType': 'measurement',
                'measurementUnit': '°C',
                'minValue': 10,
                'maxValue': 4,
              },
            ],
          });
        },
      );

      test(
        'editing a Checklist Template increments version in place and replaces '
        'roles and items transactionally without mutating existing Checklist '
        'Runs',
        () async {
          final admin = await _loginAdmin(harness);

          final createResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin.accessToken}',
            },
            body: jsonEncode(
              const CreateChecklistTemplateRequest(
                title: 'Opening Kitchen',
                assignedRoles: <StaffRole>[StaffRole.cook],
                scheduleType: ChecklistScheduleType.daily,
                openTime: '06:00',
                dueTime: '08:30',
                items: <ChecklistTemplateItemInput>[
                  ChecklistTemplateItemInput(
                    label: 'Turn on ovens',
                    itemType: ChecklistItemType.checkbox,
                  ),
                  ChecklistTemplateItemInput(
                    label: 'Cooler temp',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: '°C',
                    minValue: 0,
                    maxValue: 4,
                  ),
                ],
              ).toJson(),
            ),
          );
          expect(createResp.statusCode, HttpStatus.created);
          final v1 = ChecklistTemplate.fromJson(
            jsonDecode(createResp.body) as Map<String, Object?>,
          );
          expect(v1.version, 1);

          // Seed a snapshotted Checklist Run and Run Item referencing v1.
          final runInsert = await harness.dependencies.pool.execute(
            Sql.named('''
              INSERT INTO checklist_runs (
                template_id,
                template_version,
                title,
                assigned_roles,
                run_type,
                scheduled_date,
                due_at
              )
              VALUES (
                @templateId,
                1,
                'Opening Kitchen',
                @roles,
                'scheduled',
                @scheduledDate,
                @dueAt
              )
              RETURNING id
            '''),
            parameters: <String, Object?>{
              'templateId': v1.id,
              'roles': TypedValue(Type.textArray, <String>['cook']),
              'scheduledDate': TypedValue(Type.date, DateTime.utc(2026, 12, 9)),
              'dueAt': DateTime.utc(2026, 12, 9, 14, 30),
            },
          );
          final runId = runInsert.first[0]! as String;
          await harness.dependencies.pool.execute(
            Sql.named('''
              INSERT INTO checklist_run_items (
                run_id,
                template_item_id,
                sort_order,
                label,
                item_type
              )
              VALUES (@runId, @templateItemId, 0, 'Turn on ovens', 'checkbox')
            '''),
            parameters: <String, Object?>{
              'runId': runId,
              'templateItemId': v1.items.first.id,
            },
          );

          // Edit the template: rename, change schedule, change roles, reorder
          // & replace items.
          harness.clock.advance(const Duration(minutes: 10));
          final updateResp = await harness.httpClient.put(
            harness.uri(checklistTemplatePath(v1.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${admin.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistTemplateRequest(
                title: 'Opening Kitchen (Updated)',
                description: 'Includes sanitizer check',
                assignedRoles: <StaffRole>[StaffRole.cook, StaffRole.packager],
                scheduleType: ChecklistScheduleType.weekdays,
                openTime: '06:30',
                dueTime: '09:00',
                items: <ChecklistTemplateItemInput>[
                  ChecklistTemplateItemInput(
                    label: 'Cooler temp',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: '°C',
                    minValue: 0,
                    maxValue: 4,
                    photoRequirement: ChecklistPhotoRequirement.required,
                  ),
                  ChecklistTemplateItemInput(
                    label: 'Sanitizer bucket ppm',
                    itemType: ChecklistItemType.measurement,
                    measurementUnit: 'ppm',
                    minValue: 200,
                  ),
                ],
              ).toJson(),
            ),
          );
          expect(updateResp.statusCode, HttpStatus.ok);
          final v2 = ChecklistTemplate.fromJson(
            jsonDecode(updateResp.body) as Map<String, Object?>,
          );
          expect(v2.id, v1.id);
          expect(v2.version, 2);
          expect(v2.title, 'Opening Kitchen (Updated)');
          expect(v2.scheduleType, ChecklistScheduleType.weekdays);
          expect(
            v2.assignedRoles,
            equals(const <StaffRole>[StaffRole.cook, StaffRole.packager]),
          );
          expect(v2.items.map((i) => i.label).toList(), <String>[
            'Cooler temp',
            'Sanitizer bucket ppm',
          ]);

          // Existing snapshotted Checklist Run and Run Items are untouched.
          final runRows = await harness.dependencies.pool.execute(
            Sql.named('''
              SELECT template_version, title, assigned_roles
              FROM checklist_runs
              WHERE id = @runId
            '''),
            parameters: <String, Object?>{'runId': runId},
          );
          expect(runRows.first[0], 1);
          expect(runRows.first[1], 'Opening Kitchen');
          expect(runRows.first[2], equals(<String>['cook']));

          final runItemRows = await harness.dependencies.pool.execute(
            Sql.named('''
              SELECT label, item_type
              FROM checklist_run_items
              WHERE run_id = @runId
            '''),
            parameters: <String, Object?>{'runId': runId},
          );
          expect(runItemRows, hasLength(1));
          expect(runItemRows.first[0], 'Turn on ovens');
          expect(runItemRows.first[1], 'checkbox');
        },
      );

      test(
        'deactivating and reactivating preserves history without bumping '
        'version and enforces RBAC and Station visibility boundaries',
        () async {
          final admin = await _loginAdmin(harness);
          final manager = await _insertAndLoginStaff(
            harness,
            displayName: 'Jordan Manager',
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
            roles: const <StaffRole>[StaffRole.manager],
          );
          final cook = await _insertAndLoginStaff(
            harness,
            displayName: 'Sam Cook',
            email: 'cook@shellysbistro.local',
            password: 'cook-password',
            roles: const <StaffRole>[StaffRole.cook],
          );
          final driver = await _insertAndLoginStaff(
            harness,
            displayName: 'Maya Driver',
            email: 'driver@shellysbistro.local',
            password: 'driver-password',
            roles: const <StaffRole>[StaffRole.driver],
          );

          final kitchenStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );
          final packagingStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Packaging Counter',
            defaultView: StationDefaultView.packaging,
          );

          Future<ChecklistTemplate> createTemplate(
            CreateChecklistTemplateRequest request,
          ) async {
            final resp = await harness.httpClient.post(
              harness.uri(checklistTemplatesPath),
              headers: <String, String>{
                'content-type': 'application/json',
                'authorization': 'Bearer ${admin.accessToken}',
              },
              body: jsonEncode(request.toJson()),
            );
            expect(resp.statusCode, HttpStatus.created);
            return ChecklistTemplate.fromJson(
              jsonDecode(resp.body) as Map<String, Object?>,
            );
          }

          final cookTemplate = await createTemplate(
            const CreateChecklistTemplateRequest(
              title: 'Line Opening',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '06:00',
              dueTime: '08:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check grill',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final packagingTemplate = await createTemplate(
            CreateChecklistTemplateRequest(
              title: 'Packaging Seal Check',
              assignedRoles: const <StaffRole>[StaffRole.packager],
              defaultStationId: packagingStation.station.id,
              scheduleType: ChecklistScheduleType.adHoc,
              items: const <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check thermal labels',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final driverKitchenStationTemplate = await createTemplate(
            CreateChecklistTemplateRequest(
              title: 'Kitchen Dispatch Handoff',
              assignedRoles: const <StaffRole>[StaffRole.driver],
              defaultStationId: kitchenStation.station.id,
              scheduleType: ChecklistScheduleType.adHoc,
              items: const <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Confirm insulated bags',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // Deactivate Line Opening: version stays 1, isActive becomes false.
          final deactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateDeactivatePath(cookTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(deactivateResp.statusCode, HttpStatus.ok);
          final deactivated = ChecklistTemplate.fromJson(
            jsonDecode(deactivateResp.body) as Map<String, Object?>,
          );
          expect(deactivated.isActive, isFalse);
          expect(deactivated.version, 1);

          // Manager sees all active & archived templates with includeInactive.
          final managerAllResp = await harness.httpClient.get(
            harness.uri('$checklistTemplatesPath?includeInactive=true'),
            headers: <String, String>{
              'authorization': 'Bearer ${manager.accessToken}',
            },
          );
          expect(managerAllResp.statusCode, HttpStatus.ok);
          final managerAll = ChecklistTemplateListResponse.fromJson(
            jsonDecode(managerAllResp.body) as Map<String, Object?>,
          ).templates;
          expect(managerAll, hasLength(3));
          expect(
            managerAll.firstWhere((t) => t.id == cookTemplate.id).isActive,
            isFalse,
          );

          // Operational Cook sees zero active templates (Line Opening is
          // archived) even if requesting includeInactive=true.
          final cookListResp = await harness.httpClient.get(
            harness.uri('$checklistTemplatesPath?includeInactive=true'),
            headers: <String, String>{
              'authorization': 'Bearer ${cook.accessToken}',
            },
          );
          expect(cookListResp.statusCode, HttpStatus.ok);
          final cookTemplates = ChecklistTemplateListResponse.fromJson(
            jsonDecode(cookListResp.body) as Map<String, Object?>,
          ).templates;
          expect(cookTemplates, isEmpty);

          // Cook cannot read an inactive or unassigned template by ID.
          final cookGetInactiveResp = await harness.httpClient.get(
            harness.uri(checklistTemplatePath(cookTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${cook.accessToken}',
            },
          );
          expect(cookGetInactiveResp.statusCode, HttpStatus.forbidden);

          // Driver sees only their active assigned template.
          final driverListResp = await harness.httpClient.get(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'authorization': 'Bearer ${driver.accessToken}',
            },
          );
          expect(driverListResp.statusCode, HttpStatus.ok);
          final driverTemplates = ChecklistTemplateListResponse.fromJson(
            jsonDecode(driverListResp.body) as Map<String, Object?>,
          ).templates;
          expect(
            driverTemplates.map((t) => t.id).toList(),
            equals(<String>[driverKitchenStationTemplate.id]),
          );

          // Reactivate Line Opening.
          final reactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateReactivatePath(cookTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(reactivateResp.statusCode, HttpStatus.ok);
          final reactivated = ChecklistTemplate.fromJson(
            jsonDecode(reactivateResp.body) as Map<String, Object?>,
          );
          expect(reactivated.isActive, isTrue);
          expect(reactivated.version, 1);

          // Kitchen Station sees active templates matching its view role
          // (Cook -> Line Opening) OR its defaultStationId
          // (Kitchen Dispatch Handoff), and NOT Packaging Seal Check.
          final kitchenListResp = await harness.httpClient.get(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
          );
          expect(kitchenListResp.statusCode, HttpStatus.ok);
          final kitchenTemplates = ChecklistTemplateListResponse.fromJson(
            jsonDecode(kitchenListResp.body) as Map<String, Object?>,
          ).templates;
          expect(
            kitchenTemplates.map((t) => t.id).toSet(),
            equals(<String>{
              cookTemplate.id,
              driverKitchenStationTemplate.id,
            }),
          );

          // Packaging Station sees Packaging Seal Check and not Kitchen ones.
          final packagingListResp = await harness.httpClient.get(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'authorization': 'Bearer ${packagingStation.deviceToken}',
            },
          );
          expect(packagingListResp.statusCode, HttpStatus.ok);
          final packagingTemplates = ChecklistTemplateListResponse.fromJson(
            jsonDecode(packagingListResp.body) as Map<String, Object?>,
          ).templates;
          expect(
            packagingTemplates.map((t) => t.id).toList(),
            equals(<String>[packagingTemplate.id]),
          );

          // Mutations strictly require individual Admin session:
          // Manager gets 403 forbidden; Station gets 403
          // individual_session_required; unauthenticated gets 401.
          final sampleBody = jsonEncode(
            const CreateChecklistTemplateRequest(
              title: 'Unauthorized Template',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Item',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ).toJson(),
          );

          final unauthResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: const <String, String>{'content-type': 'application/json'},
            body: sampleBody,
          );
          expect(unauthResp.statusCode, HttpStatus.unauthorized);

          final managerCreateResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${manager.accessToken}',
            },
            body: sampleBody,
          );
          expect(managerCreateResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(managerCreateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.forbidden,
          );

          final managerUpdateResp = await harness.httpClient.put(
            harness.uri(checklistTemplatePath(cookTemplate.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${manager.accessToken}',
            },
            body: sampleBody,
          );
          expect(managerUpdateResp.statusCode, HttpStatus.forbidden);

          final managerDeactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateDeactivatePath(cookTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${manager.accessToken}',
            },
          );
          expect(managerDeactivateResp.statusCode, HttpStatus.forbidden);

          final stationCreateResp = await harness.httpClient.post(
            harness.uri(checklistTemplatesPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
            body: sampleBody,
          );
          expect(stationCreateResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stationCreateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );

          final stationDeactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateDeactivatePath(cookTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
          );
          expect(stationDeactivateResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(stationDeactivateResp.body) as Map<String, Object?>,
            ).error.code,
            ApiErrorCodes.individualSessionRequired,
          );
        },
      );
    },
  );
}
