import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Map<String, Object?> _decodeJson(String body) =>
    Map<String, Object?>.from(jsonDecode(body) as Map<Object?, Object?>);

Future<AuthSession> _login(
  ApiTestHarness harness, {
  required String email,
  required String password,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(authLoginPath),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      IndividualLoginRequest(email: email, password: password).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.ok, reason: response.body);
  return AuthSession.fromJson(_decodeJson(response.body));
}

Future<StaffMemberSummary> _createStaff(
  ApiTestHarness harness, {
  required String adminToken,
  required String displayName,
  required String email,
  required String password,
  required List<StaffRole> roles,
}) async {
  final response = await harness.httpClient.post(
    harness.uri(adminStaffPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateStaffMemberRequest(
        displayName: displayName,
        email: email,
        password: password,
        roles: roles,
      ).toJson(),
    ),
  );
  expect(response.statusCode, HttpStatus.created, reason: response.body);
  return StaffMemberSummary.fromJson(_decodeJson(response.body));
}

Future<StationSession> _pairStation(
  ApiTestHarness harness, {
  required String adminToken,
  required String name,
  StationDefaultView defaultView = StationDefaultView.packaging,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri(adminStationsPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(
      CreateStationRequest(name: name, defaultView: defaultView).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created, reason: createResp.body);
  final station = StationSummary.fromJson(_decodeJson(createResp.body));

  final codeResp = await harness.httpClient.post(
    harness.uri(adminStationPairingCodePath(station.id)),
    headers: <String, String>{'authorization': 'Bearer $adminToken'},
  );
  expect(codeResp.statusCode, HttpStatus.ok, reason: codeResp.body);
  final pairingCode = StationPairingCode.fromJson(_decodeJson(codeResp.body));

  final pairResp = await harness.httpClient.post(
    harness.uri(stationPairPath),
    headers: const <String, String>{'content-type': 'application/json'},
    body: jsonEncode(
      PairStationRequest(pairingCode: pairingCode.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok, reason: pairResp.body);
  return StationSession.fromJson(_decodeJson(pairResp.body));
}

void main() {
  late ApiTestHarness harness;
  late String adminToken;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      initialTimeUtc: DateTime.utc(2026, 12, 17, 14),
    );
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  setUp(() async {
    await harness.resetState();
    harness.clock.set(DateTime.utc(2026, 12, 17, 14));
    final adminSession = await _login(
      harness,
      email: harness.dependencies.config.auth.bootstrapAdminEmail,
      password: harness.dependencies.config.auth.bootstrapAdminPassword,
    );
    adminToken = adminSession.accessToken;
  });

  group('Menu Item & Pack Rule catalog endpoints (Seam 1)', () {
    const sampleRules = <PackRuleInput>[
      PackRuleInput(
        componentName: 'Bison Stew Chafing Tray',
        zone: PackZone.hot,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.fixed,
        quantity: 1,
        unitLabel: 'tray',
        labelTemplate: 'HOT — Bison Stew',
      ),
      PackRuleInput(
        componentName: 'Bannock Roll',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.dayOf,
        quantityMode: PackQuantityMode.perUnit,
        quantity: 1,
        unitLabel: 'roll',
      ),
      PackRuleInput(
        componentName: 'Serving Tongs',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.ratio,
        quantity: 1,
        ratioDivisor: 15,
        unitLabel: 'tongs',
        packNotes: 'Wrap in clean linen.',
      ),
      PackRuleInput(
        componentName: 'Cutlery Set',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantityMode: PackQuantityMode.weightPerUnit,
        weightPerUnit: 18,
        unitLabel: 'g',
      ),
    ];

    test(
      'Admin creates, lists, fetches, updates (replacing/reordering rules), '
      'deactivates, and reactivates Menu Items',
      () async {
        // 1. Create with all 4 quantity modes
        final createResp = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(
            const CreateMenuItemRequest(
              name: 'Bison Stew Buffet',
              skuOrInvoiceCode: 'CAT-BISON-01',
              category: 'Hot Entrees',
              defaultColdLeadMinutes: 50,
              defaultHotLeadMinutes: 25,
              packRules: sampleRules,
            ).toJson(),
          ),
        );
        expect(
          createResp.statusCode,
          HttpStatus.created,
          reason: createResp.body,
        );
        final created = MenuItem.fromJson(_decodeJson(createResp.body));
        expect(created.name, 'Bison Stew Buffet');
        expect(created.skuOrInvoiceCode, 'CAT-BISON-01');
        expect(created.category, 'Hot Entrees');
        expect(created.defaultColdLeadMinutes, 50);
        expect(created.defaultHotLeadMinutes, 25);
        expect(created.isActive, isTrue);
        expect(created.packRules, hasLength(4));
        expect(
          created.packRules.map((r) => r.sortOrder).toList(),
          <int>[0, 1, 2, 3],
        );
        expect(created.packRules[2].ratioDivisor, 15);
        expect(created.packRules[3].weightPerUnit, 18);

        // 2. Fetch by ID
        final getResp = await harness.httpClient.get(
          harness.uri(menuItemPath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(getResp.statusCode, HttpStatus.ok, reason: getResp.body);
        expect(MenuItem.fromJson(_decodeJson(getResp.body)), equals(created));

        // 3. Update (replace & reorder Pack Rules transactionally)
        harness.clock.advance(const Duration(minutes: 5));
        final updateResp = await harness.httpClient.put(
          harness.uri(menuItemPath(created.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(
            const UpdateMenuItemRequest(
              name: 'Bison Stew Buffet (Deluxe)',
              skuOrInvoiceCode: 'CAT-BISON-02',
              category: 'Signature Entrees',
              defaultColdLeadMinutes: 60,
              defaultHotLeadMinutes: 30,
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Cutlery Set',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.weightPerUnit,
                  weightPerUnit: 20,
                  unitLabel: 'g',
                ),
                PackRuleInput(
                  componentName: 'Serving Tongs',
                  zone: PackZone.dry,
                  prepHorizon: PackPrepHorizon.advance,
                  quantityMode: PackQuantityMode.ratio,
                  quantity: 1,
                  ratioDivisor: 12,
                  unitLabel: 'tongs',
                ),
              ],
            ).toJson(),
          ),
        );
        expect(updateResp.statusCode, HttpStatus.ok, reason: updateResp.body);
        final updated = MenuItem.fromJson(_decodeJson(updateResp.body));
        expect(updated.id, created.id);
        expect(updated.name, 'Bison Stew Buffet (Deluxe)');
        expect(updated.skuOrInvoiceCode, 'CAT-BISON-02');
        expect(updated.packRules, hasLength(2));
        expect(updated.packRules[0].componentName, 'Cutlery Set');
        expect(updated.packRules[0].weightPerUnit, 20);
        expect(updated.packRules[0].sortOrder, 0);
        expect(updated.packRules[1].componentName, 'Serving Tongs');
        expect(updated.packRules[1].ratioDivisor, 12);
        expect(updated.packRules[1].sortOrder, 1);

        // 4. Hard DELETE is not supported (405 Method Not Allowed)
        final deleteResp = await harness.httpClient.delete(
          harness.uri(menuItemPath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(deleteResp.statusCode, HttpStatus.methodNotAllowed);

        // 5. Deactivate (soft archive)
        final deactivateResp = await harness.httpClient.post(
          harness.uri(menuItemDeactivatePath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(
          deactivateResp.statusCode,
          HttpStatus.ok,
          reason: deactivateResp.body,
        );
        final archived = MenuItem.fromJson(_decodeJson(deactivateResp.body));
        expect(archived.isActive, isFalse);

        // Default list excludes archived items
        final activeListResp = await harness.httpClient.get(
          harness.uri(menuItemsPath),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(activeListResp.statusCode, HttpStatus.ok);
        final activeList = MenuItemListResponse.fromJson(
          _decodeJson(activeListResp.body),
        );
        expect(activeList.menuItems, isEmpty);

        // includeInactive=true includes archived items
        final allListResp = await harness.httpClient.get(
          harness.uri('$menuItemsPath?includeInactive=true'),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(allListResp.statusCode, HttpStatus.ok);
        final allList = MenuItemListResponse.fromJson(
          _decodeJson(allListResp.body),
        );
        expect(allList.menuItems, hasLength(1));
        expect(allList.menuItems.single.isActive, isFalse);

        // 6. Reactivate
        final reactivateResp = await harness.httpClient.post(
          harness.uri(menuItemReactivatePath(created.id)),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(
          reactivateResp.statusCode,
          HttpStatus.ok,
          reason: reactivateResp.body,
        );
        final reactivated = MenuItem.fromJson(_decodeJson(reactivateResp.body));
        expect(reactivated.isActive, isTrue);

        final activeAfterResp = await harness.httpClient.get(
          harness.uri(menuItemsPath),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(
          MenuItemListResponse.fromJson(_decodeJson(activeAfterResp.body))
              .menuItems,
          hasLength(1),
        );
      },
    );

    test(
      'Manager has read-only access; Manager, operational Roles, and Station '
      'tokens are rejected on catalog mutations',
      () async {
        // Seed one Menu Item as Admin
        final createResp = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(
            const CreateMenuItemRequest(
              name: 'Wild Rice Salad',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Salad Bowl',
                  zone: PackZone.cold,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'bowl',
                ),
              ],
            ).toJson(),
          ),
        );
        final seeded = MenuItem.fromJson(_decodeJson(createResp.body));

        // Create Manager, Cook, and Station sessions
        await _createStaff(
          harness,
          adminToken: adminToken,
          displayName: 'Jordan Manager',
          email: 'manager@shellysbistro.local',
          password: 'manager-password',
          roles: const <StaffRole>[StaffRole.manager],
        );
        final managerSession = await _login(
          harness,
          email: 'manager@shellysbistro.local',
          password: 'manager-password',
        );

        await _createStaff(
          harness,
          adminToken: adminToken,
          displayName: 'Sam Cook',
          email: 'cook@shellysbistro.local',
          password: 'cook-password',
          roles: const <StaffRole>[StaffRole.cook],
        );
        final cookSession = await _login(
          harness,
          email: 'cook@shellysbistro.local',
          password: 'cook-password',
        );

        final stationSession = await _pairStation(
          harness,
          adminToken: adminToken,
          name: 'Packaging Counter',
        );

        // Manager CAN list and view
        final managerList = await harness.httpClient.get(
          harness.uri('$menuItemsPath?includeInactive=true'),
          headers: <String, String>{
            'authorization': 'Bearer ${managerSession.accessToken}',
          },
        );
        expect(managerList.statusCode, HttpStatus.ok);
        expect(
          MenuItemListResponse.fromJson(_decodeJson(managerList.body))
              .menuItems,
          hasLength(1),
        );

        final managerGet = await harness.httpClient.get(
          harness.uri(menuItemPath(seeded.id)),
          headers: <String, String>{
            'authorization': 'Bearer ${managerSession.accessToken}',
          },
        );
        expect(managerGet.statusCode, HttpStatus.ok);

        // Manager CANNOT create, update, deactivate, or reactivate
        final validPayload = jsonEncode(
          const CreateMenuItemRequest(
            name: 'Unauthorized Item',
            packRules: <PackRuleInput>[
              PackRuleInput(
                componentName: 'Box',
                zone: PackZone.dry,
                prepHorizon: PackPrepHorizon.advance,
                quantityMode: PackQuantityMode.fixed,
                quantity: 1,
                unitLabel: 'box',
              ),
            ],
          ).toJson(),
        );

        for (final resp in <Future<http.Response>>[
          harness.httpClient.post(
            harness.uri(menuItemsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
            body: validPayload,
          ),
          harness.httpClient.put(
            harness.uri(menuItemPath(seeded.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
            body: validPayload,
          ),
          harness.httpClient.post(
            harness.uri(menuItemDeactivatePath(seeded.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          ),
          harness.httpClient.post(
            harness.uri(menuItemReactivatePath(seeded.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${managerSession.accessToken}',
            },
          ),
        ]) {
          final r = await resp;
          expect(r.statusCode, HttpStatus.forbidden);
          final env = ApiErrorEnvelope.fromJson(_decodeJson(r.body));
          expect(env.error.code, ApiErrorCodes.forbidden);
        }

        // Cook is rejected on create and update
        final cookCreate = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${cookSession.accessToken}',
          },
          body: validPayload,
        );
        expect(cookCreate.statusCode, HttpStatus.forbidden);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(cookCreate.body)).error.code,
          ApiErrorCodes.forbidden,
        );

        // Station token is rejected with individual_session_required
        final stationCreate = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer ${stationSession.deviceToken}',
          },
          body: validPayload,
        );
        expect(stationCreate.statusCode, HttpStatus.forbidden);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(stationCreate.body)).error.code,
          ApiErrorCodes.individualSessionRequired,
        );

        final stationList = await harness.httpClient.get(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'authorization': 'Bearer ${stationSession.deviceToken}',
          },
        );
        expect(stationList.statusCode, HttpStatus.forbidden);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(stationList.body)).error.code,
          ApiErrorCodes.individualSessionRequired,
        );
      },
    );

    test(
      'rejects invalid Pack Rule invariants with structured invalid_pack_rule '
      'errors on both create and update, and returns 404 for unknown IDs',
      () async {
        // Invalid ratio rule missing ratioDivisor on create
        final invalidRatioResp = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(<String, Object?>{
            'name': 'Bad Ratio Item',
            'packRules': <Map<String, Object?>>[
              <String, Object?>{
                'componentName': 'Tongs',
                'zone': 'dry',
                'prepHorizon': 'advance',
                'quantityMode': 'ratio',
                'quantity': 1,
                'unitLabel': 'tongs',
              },
            ],
          }),
        );
        expect(invalidRatioResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(invalidRatioResp.body))
              .error
              .code,
          ApiErrorCodes.invalidPackRule,
        );

        // Create valid item, then attempt invalid update
        // (weight_per_unit with quantity)
        final validResp = await harness.httpClient.post(
          harness.uri(menuItemsPath),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(
            const CreateMenuItemRequest(
              name: 'Valid Item',
              packRules: <PackRuleInput>[
                PackRuleInput(
                  componentName: 'Tray',
                  zone: PackZone.hot,
                  prepHorizon: PackPrepHorizon.dayOf,
                  quantityMode: PackQuantityMode.fixed,
                  quantity: 1,
                  unitLabel: 'tray',
                ),
              ],
            ).toJson(),
          ),
        );
        final item = MenuItem.fromJson(_decodeJson(validResp.body));

        final invalidUpdateResp = await harness.httpClient.put(
          harness.uri(menuItemPath(item.id)),
          headers: <String, String>{
            'content-type': 'application/json',
            'authorization': 'Bearer $adminToken',
          },
          body: jsonEncode(<String, Object?>{
            'name': 'Valid Item',
            'packRules': <Map<String, Object?>>[
              <String, Object?>{
                'componentName': 'Cutlery',
                'zone': 'dry',
                'prepHorizon': 'advance',
                'quantityMode': 'weight_per_unit',
                'quantity': 1,
                'weightPerUnit': 18,
                'unitLabel': 'g',
              },
            ],
          }),
        );
        expect(invalidUpdateResp.statusCode, HttpStatus.badRequest);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(invalidUpdateResp.body))
              .error
              .code,
          ApiErrorCodes.invalidPackRule,
        );

        // 404 on unknown UUID
        final missingResp = await harness.httpClient.get(
          harness.uri(menuItemPath('00000000-0000-4000-8000-000000000099')),
          headers: <String, String>{'authorization': 'Bearer $adminToken'},
        );
        expect(missingResp.statusCode, HttpStatus.notFound);
        expect(
          ApiErrorEnvelope.fromJson(_decodeJson(missingResp.body)).error.code,
          ApiErrorCodes.notFound,
        );
      },
    );
  });
}
