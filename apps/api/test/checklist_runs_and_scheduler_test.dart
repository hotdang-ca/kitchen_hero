import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kitchen_hero_api/kitchen_hero_api.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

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

Future<({String id, AuthSession? session})> _insertStaff(
  ApiTestHarness harness, {
  required String displayName,
  required List<StaffRole> roles,
  String? email,
  String? password,
  String? pin,
}) async {
  final now = harness.clock.nowUtc();
  final passwordHash = password == null
      ? null
      : harness.dependencies.passwordHasher.hash(password);
  final pinHash =
      pin == null ? null : harness.dependencies.passwordHasher.hash(pin);
  final inserted = await harness.dependencies.pool.execute(
    Sql.named('''
      INSERT INTO staff_members (
        display_name,
        email,
        password_hash,
        pin_hash,
        is_active,
        created_at,
        updated_at
      )
      VALUES (
        @displayName,
        @email,
        @passwordHash,
        @pinHash,
        TRUE,
        @createdAt,
        @updatedAt
      )
      RETURNING id
    '''),
    parameters: <String, Object?>{
      'displayName': displayName,
      'email': TypedValue(Type.text, email?.toLowerCase()),
      'passwordHash': TypedValue(Type.text, passwordHash),
      'pinHash': TypedValue(Type.text, pinHash),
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

  AuthSession? session;
  if (email != null && password != null) {
    final resp = await harness.httpClient.post(
      harness.uri('/api/v1/auth/login'),
      headers: const <String, String>{'content-type': 'application/json'},
      body: jsonEncode(
        IndividualLoginRequest(email: email, password: password).toJson(),
      ),
    );
    expect(resp.statusCode, HttpStatus.ok);
    session = AuthSession.fromJson(
      jsonDecode(resp.body) as Map<String, Object?>,
    );
  }
  return (id: staffId, session: session);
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
    body: jsonEncode(
      PairStationRequest(pairingCode: code.pairingCode).toJson(),
    ),
  );
  expect(pairResp.statusCode, HttpStatus.ok);
  return StationSession.fromJson(
    jsonDecode(pairResp.body) as Map<String, Object?>,
  );
}

Future<StationActingSession> _verifyStationPin(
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
  expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
  return StationActingSession.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<ChecklistTemplate> _createTemplate(
  ApiTestHarness harness, {
  required String adminToken,
  required CreateChecklistTemplateRequest request,
}) async {
  final resp = await harness.httpClient.post(
    harness.uri(checklistTemplatesPath),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminToken',
    },
    body: jsonEncode(request.toJson()),
  );
  expect(resp.statusCode, HttpStatus.created, reason: resp.body);
  return ChecklistTemplate.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<ChecklistRunListResponse> _listRuns(
  ApiTestHarness harness, {
  required String token,
  String? date,
}) async {
  final path =
      date == null ? checklistRunsPath : '$checklistRunsPath?date=$date';
  final resp = await harness.httpClient.get(
    harness.uri(path),
    headers: <String, String>{'authorization': 'Bearer $token'},
  );
  expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
  return ChecklistRunListResponse.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

Future<ChecklistRunDetail> _getRunDetail(
  ApiTestHarness harness, {
  required String token,
  required String runId,
}) async {
  final resp = await harness.httpClient.get(
    harness.uri(checklistRunPath(runId)),
    headers: <String, String>{'authorization': 'Bearer $token'},
  );
  expect(resp.statusCode, HttpStatus.ok, reason: resp.body);
  return ChecklistRunDetail.fromJson(
    jsonDecode(resp.body) as Map<String, Object?>,
  );
}

class _WsChecklistsClient {
  _WsChecklistsClient._(this._channel) {
    _sub = _channel.stream.listen((raw) {
      final decoded = jsonDecode(raw as String) as Map<String, Object?>;
      messages.add(RealtimeServerMessage.fromJson(decoded));
    });
  }

  final IOWebSocketChannel _channel;
  late final StreamSubscription<Object?> _sub;
  final List<RealtimeServerMessage> messages = <RealtimeServerMessage>[];

  static Future<_WsChecklistsClient> connectAndSubscribe(
    ApiTestHarness harness, {
    required String token,
  }) async {
    final channel = IOWebSocketChannel.connect(
      harness.wsUri(realtimeEventsPath),
      headers: <String, Object>{'authorization': 'Bearer $token'},
    );
    await channel.ready;
    final client = _WsChecklistsClient._(channel);
    channel.sink.add(
      jsonEncode(
        const SubscribeTopicsMessage(
          topics: <EventTopic>[EventTopic.checklists],
        ).toJson(),
      ),
    );
    await client.waitUntil(
      (msgs) => msgs.any((m) => m is SubscribedMessage),
    );
    return client;
  }

  List<RealtimeEventEnvelope> get events => messages
      .whereType<EventServerMessage>()
      .map((m) => m.event)
      .toList(growable: false);

  Future<void> waitUntil(
    bool Function(List<RealtimeServerMessage> msgs) predicate, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!predicate(messages)) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for WebSocket condition. Messages: $messages');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> close() async {
    await _sub.cancel();
    await _channel.sink.close();
  }
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start(
      // Monday 2026-07-06 07:00 America/Winnipeg (UTC-5)
      initialTimeUtc: DateTime.utc(2026, 7, 6, 12),
    );
  });

  setUp(() async {
    // Reset to Monday 2026-07-06 07:00 America/Winnipeg (UTC-5)
    harness.clock.set(DateTime.utc(2026, 7, 6, 12));
    await harness.resetState();
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group(
    'Checklist Run scheduler, ad-hoc runs & visibility '
    '(Seam 1: real PostgreSQL + Dart Frog)',
    () {
      test(
        'generates daily, weekdays, and weekly scheduled runs idempotently '
        'in bistro timezone and preserves snapshotted items across template '
        'edits',
        () async {
          final admin = await _loginAdmin(harness);

          // Create templates at Monday 07:00 local (before 08:00 openTime).
          final dailyTemplate = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Daily Opening',
              description: 'Morning safety checks',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Turn on ovens',
                  itemType: ChecklistItemType.checkbox,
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
                  label: 'Optional prep note',
                  itemType: ChecklistItemType.checkbox,
                  isRequired: false,
                ),
              ],
            ),
          );

          await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Weekday Prep',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.weekdays,
              openTime: '08:00',
              dueTime: '11:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check catering schedule',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Wednesday Deep Clean',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.weekly,
              openTime: '08:00',
              dueTime: '12:00',
              weeklyDays: <int>[3], // Wednesday
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Degrease hood filters',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // 07:30 local -> before open_time -> zero runs generated.
          harness.clock.set(DateTime.utc(2026, 7, 6, 12, 30));
          final adminAt0730 = await _loginAdmin(harness);
          final beforeOpen =
              await _listRuns(harness, token: adminAt0730.accessToken);
          expect(beforeOpen.date, equals('2026-07-06'));
          expect(beforeOpen.todayDate, equals('2026-07-06'));
          expect(beforeOpen.bistroTimezone, equals('America/Winnipeg'));
          expect(beforeOpen.runs, isEmpty);

          // 08:00 local Monday -> daily + weekdays generated, weekly(Wed) not.
          harness.clock.set(DateTime.utc(2026, 7, 6, 13));
          final adminAt0800 = await _loginAdmin(harness);
          final mondayRuns =
              await _listRuns(harness, token: adminAt0800.accessToken);
          expect(
            mondayRuns.runs.map((r) => r.title),
            unorderedEquals(<String>['Daily Opening', 'Weekday Prep']),
          );

          final dailyRunSummary = mondayRuns.runs.firstWhere(
            (r) => r.templateId == dailyTemplate.id,
          );
          expect(dailyRunSummary.templateVersion, equals(1));
          expect(dailyRunSummary.runType, equals(ChecklistRunType.scheduled));
          expect(dailyRunSummary.scheduledDate, equals('2026-07-06'));
          expect(dailyRunSummary.status, equals(ChecklistRunStatus.open));
          expect(
            dailyRunSummary.dueAtUtc,
            equals(DateTime.utc(2026, 7, 6, 15)),
          );
          expect(dailyRunSummary.totalItemsCount, equals(3));
          expect(dailyRunSummary.requiredItemsCount, equals(2));
          expect(dailyRunSummary.resolvedRequiredItemsCount, equals(0));

          // Repeated read is strictly idempotent (no duplicate runs).
          final mondayRunsAgain =
              await _listRuns(harness, token: adminAt0800.accessToken);
          expect(mondayRunsAgain.runs, hasLength(2));
          expect(
            mondayRunsAgain.runs.map((r) => r.id).toSet(),
            equals(mondayRuns.runs.map((r) => r.id).toSet()),
          );

          // Edit the daily template to version 2 -> existing Monday run MUST
          // keep its v1 snapshot untouched.
          final updateResp = await harness.httpClient.put(
            harness.uri(checklistTemplatePath(dailyTemplate.id)),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${adminAt0800.accessToken}',
            },
            body: jsonEncode(
              const UpdateChecklistTemplateRequest(
                title: 'Daily Opening v2',
                description: 'Updated description',
                assignedRoles: <StaffRole>[StaffRole.packager],
                scheduleType: ChecklistScheduleType.daily,
                openTime: '08:00',
                dueTime: '10:00',
                items: <ChecklistTemplateItemInput>[
                  ChecklistTemplateItemInput(
                    label: 'Brand new v2 item',
                    itemType: ChecklistItemType.checkbox,
                  ),
                ],
              ).toJson(),
            ),
          );
          expect(updateResp.statusCode, HttpStatus.ok);

          final detail = await _getRunDetail(
            harness,
            token: adminAt0800.accessToken,
            runId: dailyRunSummary.id,
          );
          expect(detail.run.templateVersion, equals(1));
          expect(detail.run.title, equals('Daily Opening'));
          expect(detail.run.description, equals('Morning safety checks'));
          expect(detail.run.assignedRoles, equals(<StaffRole>[StaffRole.cook]));
          expect(
            detail.items.map((i) => i.label).toList(),
            equals(<String>[
              'Turn on ovens',
              'Walk-in cooler temp',
              'Optional prep note',
            ]),
          );
          expect(detail.items[1].minValue, equals(0));
          expect(detail.items[1].maxValue, equals(4));
          expect(detail.items[1].measurementUnit, equals('°C'));
          expect(
            detail.items[1].photoRequirement,
            equals(ChecklistPhotoRequirement.required),
          );

          // Monday 20:00 local = Tuesday 01:00 UTC -> bistro today is STILL
          // 2026-07-06 (does not prematurely roll over on UTC midnight).
          harness.clock.set(DateTime.utc(2026, 7, 7, 1));
          final adminLateMon = await _loginAdmin(harness);
          final lateMonday =
              await _listRuns(harness, token: adminLateMon.accessToken);
          expect(lateMonday.todayDate, equals('2026-07-06'));
          expect(lateMonday.date, equals('2026-07-06'));

          // Wednesday 2026-07-08 08:15 local -> daily (now v2), weekdays, AND
          // weekly(Wed) all generate.
          harness.clock.set(DateTime.utc(2026, 7, 8, 13, 15));
          final adminWed = await _loginAdmin(harness);
          final wedRuns = await _listRuns(harness, token: adminWed.accessToken);
          expect(wedRuns.todayDate, equals('2026-07-08'));
          expect(
            wedRuns.runs.map((r) => r.title),
            unorderedEquals(<String>[
              'Daily Opening v2',
              'Weekday Prep',
              'Wednesday Deep Clean',
            ]),
          );
          final wedDaily = wedRuns.runs.firstWhere(
            (r) => r.templateId == dailyTemplate.id,
          );
          expect(wedDaily.templateVersion, equals(2));

          // Saturday 2026-07-11 08:30 local -> ONLY daily generates (neither
          // weekdays nor weekly(Wed)).
          harness.clock.set(DateTime.utc(2026, 7, 11, 13, 30));
          final adminSat = await _loginAdmin(harness);
          final satRuns = await _listRuns(harness, token: adminSat.accessToken);
          expect(satRuns.todayDate, equals('2026-07-11'));
          expect(
            satRuns.runs.map((r) => r.title).toList(),
            equals(<String>['Daily Opening v2']),
          );
        },
      );

      test(
        'mid-day creation and reactivation generate today immediately inside '
        '[open_time, due_time) and defer until the next scheduled day when '
        'past due_time',
        () async {
          // Monday 2026-07-06 09:00 local (14:00 UTC)
          harness.clock.set(DateTime.utc(2026, 7, 6, 14));
          final admin = await _loginAdmin(harness);
          final ws = await _WsChecklistsClient.connectAndSubscribe(
            harness,
            token: admin.accessToken,
          );
          addTearDown(ws.close);

          // 1. Create a template whose window [08:00, 10:00) contains 09:00 ->
          //    generates immediately and broadcasts checklist.run_created.
          final inWindow = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'In-Window Morning Check',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check prep line',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          await ws.waitUntil(
            (msgs) => msgs.whereType<EventServerMessage>().any(
                  (m) =>
                      m.event.eventType ==
                          RealtimeEventTypes.checklistRunCreated &&
                      m.event.payload['templateId'] == inWindow.id,
                ),
          );

          // 2. Create a template whose window [06:00, 08:30) already passed at
          //    09:00 -> MUST NOT spawn an instantly overdue run today.
          final pastDueWindow = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Early Bakery Open',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '06:00',
              dueTime: '08:30',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Preheat deck oven',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // Even after read-time catch-up AND scheduler tick at 09:05,
          // Early Bakery Open must stay deferred until tomorrow.
          harness.clock.set(DateTime.utc(2026, 7, 6, 14, 5));
          await harness.dependencies.checklistRunScheduler.runTick();
          final mondayRuns = await _listRuns(harness, token: admin.accessToken);
          expect(
            mondayRuns.runs.map((r) => r.title).toList(),
            equals(<String>['In-Window Morning Check']),
          );

          // 3. Deactivate Early Bakery Open, then advance to Tuesday 07:00
          //    (inside [06:00, 08:30)) and verify inactive template does NOT
          //    generate, then reactivate -> generates immediately!
          final deactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateDeactivatePath(pastDueWindow.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(deactivateResp.statusCode, HttpStatus.ok);

          // Also create a second template to test reactivation AFTER due_time.
          final reactivatePastDueTemplate = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Late Reactivate Morning',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '06:00',
              dueTime: '08:30',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Verify thermometers',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );
          final deact2 = await harness.httpClient.post(
            harness.uri(
              checklistTemplateDeactivatePath(reactivatePastDueTemplate.id),
            ),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(deact2.statusCode, HttpStatus.ok);

          // Tuesday 2026-07-07 07:00 local (12:00 UTC)
          harness.clock.set(DateTime.utc(2026, 7, 7, 12));
          final adminTueMorning = await _loginAdmin(harness);
          final beforeReactivate =
              await _listRuns(harness, token: adminTueMorning.accessToken);
          expect(beforeReactivate.runs, isEmpty);

          // Reactivate Early Bakery Open at 07:00 (inside [06:00, 08:30)) ->
          // generates today's run immediately!
          final reactivateInWindow = await harness.httpClient.post(
            harness.uri(checklistTemplateReactivatePath(pastDueWindow.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${adminTueMorning.accessToken}',
            },
          );
          expect(reactivateInWindow.statusCode, HttpStatus.ok);

          final afterReactivateInWindow =
              await _listRuns(harness, token: adminTueMorning.accessToken);
          expect(
            afterReactivateInWindow.runs.map((r) => r.title).toList(),
            equals(<String>['Early Bakery Open']),
          );
          expect(
            afterReactivateInWindow.runs.first.status,
            equals(ChecklistRunStatus.open),
          );

          // Tuesday 2026-07-07 09:00 local (14:00 UTC) -> past 08:30 due_time.
          // Reactivating Late Reactivate Morning must defer until Wednesday!
          harness.clock.set(DateTime.utc(2026, 7, 7, 14));
          final adminTue0900 = await _loginAdmin(harness);
          final reactivateAfterDue = await harness.httpClient.post(
            harness.uri(
              checklistTemplateReactivatePath(reactivatePastDueTemplate.id),
            ),
            headers: <String, String>{
              'authorization': 'Bearer ${adminTue0900.accessToken}',
            },
          );
          expect(reactivateAfterDue.statusCode, HttpStatus.ok);

          await harness.dependencies.checklistRunScheduler.runTick();
          final tueRuns =
              await _listRuns(harness, token: adminTue0900.accessToken);
          expect(
            tueRuns.runs.map((r) => r.title),
            isNot(contains('Late Reactivate Morning')),
          );

          // Wednesday 2026-07-08 06:15 local (11:15 UTC) -> now generates!
          harness.clock.set(DateTime.utc(2026, 7, 8, 11, 15));
          final adminWed = await _loginAdmin(harness);
          final wedRuns = await _listRuns(harness, token: adminWed.accessToken);
          expect(
            wedRuns.runs.map((r) => r.title),
            contains('Late Reactivate Morning'),
          );
        },
      );

      test(
        'periodic background scheduler and read-time catch-up transition '
        'past-due open runs to overdue, broadcast checklists WebSocket events '
        'once, and stop cleanly',
        () async {
          final admin = await _loginAdmin(harness);
          final ws = await _WsChecklistsClient.connectAndSubscribe(
            harness,
            token: admin.accessToken,
          );
          addTearDown(ws.close);

          final template = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Line Temp Sweep',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '08:10',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check hot well',
                  itemType: ChecklistItemType.measurement,
                  measurementUnit: '°C',
                  minValue: 60,
                ),
              ],
            ),
          );

          // Advance to 08:00 local (13:00 UTC) and start a fast periodic
          // scheduler instance to verify periodic timer execution & clean stop.
          harness.clock.set(DateTime.utc(2026, 7, 6, 13));
          final periodicScheduler = ChecklistRunScheduler(
            runService: harness.dependencies.checklistRunService,
            interval: const Duration(milliseconds: 30),
          )..start();
          expect(periodicScheduler.isRunning, isTrue);

          await ws.waitUntil(
            (msgs) => msgs.whereType<EventServerMessage>().any(
                  (m) =>
                      m.event.eventType ==
                          RealtimeEventTypes.checklistRunCreated &&
                      m.event.payload['templateId'] == template.id,
                ),
          );

          // Advance past due_time (08:11 local = 13:11 UTC); periodic timer
          // automatically transitions open -> overdue and broadcasts
          // checklist.run_overdue!
          harness.clock.set(DateTime.utc(2026, 7, 6, 13, 11));
          await ws.waitUntil(
            (msgs) => msgs.whereType<EventServerMessage>().any(
                  (m) =>
                      m.event.eventType ==
                          RealtimeEventTypes.checklistRunOverdue &&
                      m.event.payload['templateId'] == template.id,
                ),
          );

          await periodicScheduler.stop();
          expect(periodicScheduler.isRunning, isFalse);

          // Extra ticks / reads must NOT emit duplicate created or overdue
          // events.
          await harness.dependencies.checklistRunScheduler.runTick();
          final adminAfter = await _loginAdmin(harness);
          final runs = await _listRuns(harness, token: adminAfter.accessToken);
          expect(runs.runs, hasLength(1));
          expect(runs.runs.first.status, equals(ChecklistRunStatus.overdue));

          final createdEvents = ws.events
              .where(
                (e) =>
                    e.topic == EventTopic.checklists &&
                    e.eventType == RealtimeEventTypes.checklistRunCreated,
              )
              .toList();
          final overdueEvents = ws.events
              .where(
                (e) =>
                    e.topic == EventTopic.checklists &&
                    e.eventType == RealtimeEventTypes.checklistRunOverdue,
              )
              .toList();
          expect(createdEvents, hasLength(1));
          expect(overdueEvents, hasLength(1));
          expect(overdueEvents.first.payload['status'], equals('overdue'));
          expect(
            overdueEvents.first.payload['runId'],
            equals(runs.runs.first.id),
          );
        },
      );

      test(
        'ad-hoc Checklist Runs support multiple runs/day, optional dueAtUtc, '
        'individual and Station+PIN attribution, and reject unauthorized or '
        'inactive templates',
        () async {
          final admin = await _loginAdmin(harness);
          final cook = await _insertStaff(
            harness,
            displayName: 'Sam Cook',
            email: 'sam@shellysbistro.local',
            password: 'cook-password',
            pin: '4829',
            roles: const <StaffRole>[StaffRole.cook],
          );
          final packager = await _insertStaff(
            harness,
            displayName: 'Pat Packager',
            email: 'pat@shellysbistro.local',
            password: 'pack-password',
            roles: const <StaffRole>[StaffRole.packager],
          );
          final kitchenStation = await _createAndPairStation(
            harness,
            adminToken: admin.accessToken,
            name: 'Main Kitchen',
            defaultView: StationDefaultView.kitchen,
          );

          final scheduledCookTemplate = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Sanitation Sweep',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '10:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Wipe cutting boards',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          final inactiveTemplate = await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Archived Seasonal Check',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.adHoc,
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Inspect patio heater',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );
          final deactivateResp = await harness.httpClient.post(
            harness.uri(checklistTemplateDeactivatePath(inactiveTemplate.id)),
            headers: <String, String>{
              'authorization': 'Bearer ${admin.accessToken}',
            },
          );
          expect(deactivateResp.statusCode, HttpStatus.ok);

          // 1. Unattributed Station token rejected with acting_staff_required.
          final unattributedResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: scheduledCookTemplate.id,
              ).toJson(),
            ),
          );
          expect(unattributedResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(unattributedResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.actingStaffRequired),
          );

          // 2. Packager lacks Cook role -> rejected with forbidden.
          final forbiddenResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${packager.session!.accessToken}',
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: scheduledCookTemplate.id,
              ).toJson(),
            ),
          );
          expect(forbiddenResp.statusCode, HttpStatus.forbidden);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(forbiddenResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.forbidden),
          );

          // 3. Inactive template rejected with template_inactive (409).
          final inactiveResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: inactiveTemplate.id,
              ).toJson(),
            ),
          );
          expect(inactiveResp.statusCode, HttpStatus.conflict);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(inactiveResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.templateInactive),
          );

          // 4. Past dueAtUtc rejected with validation_error (400).
          final pastDueResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: scheduledCookTemplate.id,
                dueAtUtc: harness.clock.nowUtc().subtract(
                      const Duration(minutes: 5),
                    ),
              ).toJson(),
            ),
          );
          expect(pastDueResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(pastDueResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.validationError),
          );

          // 5. Individual Cook starts first ad-hoc run with a deadline.
          final deadlineUtc =
              harness.clock.nowUtc().add(const Duration(minutes: 10));
          final firstAdHocResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: scheduledCookTemplate.id,
                dueAtUtc: deadlineUtc,
              ).toJson(),
            ),
          );
          expect(firstAdHocResp.statusCode, HttpStatus.created);
          final firstAdHoc = ChecklistRunDetail.fromJson(
            jsonDecode(firstAdHocResp.body) as Map<String, Object?>,
          );
          expect(firstAdHoc.run.runType, equals(ChecklistRunType.adHoc));
          expect(firstAdHoc.run.dueAtUtc, equals(deadlineUtc));
          expect(firstAdHoc.run.startedByStaffMemberId, equals(cook.id));
          expect(firstAdHoc.run.startedByStaffMemberName, equals('Sam Cook'));
          expect(firstAdHoc.run.startedAtStationId, isNull);
          expect(firstAdHoc.items, hasLength(1));

          // 6. Paired Station + verified PIN starts a SECOND ad-hoc run of the
          //    same scheduled template on the same day without dueAtUtc.
          final acting = await _verifyStationPin(
            harness,
            deviceToken: kitchenStation.deviceToken,
            staffMemberId: cook.id,
            pin: '4829',
          );
          final secondAdHocResp = await harness.httpClient.post(
            harness.uri(checklistRunsPath),
            headers: <String, String>{
              'content-type': 'application/json',
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
              actingStaffTokenHeader: acting.actingToken,
            },
            body: jsonEncode(
              StartAdHocChecklistRunRequest(
                templateId: scheduledCookTemplate.id,
              ).toJson(),
            ),
          );
          expect(secondAdHocResp.statusCode, HttpStatus.created);
          final secondAdHoc = ChecklistRunDetail.fromJson(
            jsonDecode(secondAdHocResp.body) as Map<String, Object?>,
          );
          expect(secondAdHoc.run.id, isNot(equals(firstAdHoc.run.id)));
          expect(secondAdHoc.run.runType, equals(ChecklistRunType.adHoc));
          expect(secondAdHoc.run.dueAtUtc, isNull);
          expect(secondAdHoc.run.startedByStaffMemberId, equals(cook.id));
          expect(
            secondAdHoc.run.startedAtStationId,
            equals(kitchenStation.station.id),
          );

          // 7. Advance past firstAdHoc's deadline -> first flips to overdue,
          //    second (no deadline) remains open.
          harness.clock.advance(const Duration(minutes: 11));
          final detailFirst = await _getRunDetail(
            harness,
            token: admin.accessToken,
            runId: firstAdHoc.run.id,
          );
          final detailSecond = await _getRunDetail(
            harness,
            token: admin.accessToken,
            runId: secondAdHoc.run.id,
          );
          expect(detailFirst.run.status, equals(ChecklistRunStatus.overdue));
          expect(detailSecond.run.status, equals(ChecklistRunStatus.open));
        },
      );

      test(
        'enforces visibility rules for Admin/Manager (including date '
        'browsing), non-manager Roles, and paired Stations',
        () async {
          // Monday 09:00 local (14:00 UTC)
          harness.clock.set(DateTime.utc(2026, 7, 6, 14));
          final admin = await _loginAdmin(harness);
          final manager = await _insertStaff(
            harness,
            displayName: 'Jordan Manager',
            email: 'manager@shellysbistro.local',
            password: 'manager-password',
            roles: const <StaffRole>[StaffRole.manager],
          );
          final cook = await _insertStaff(
            harness,
            displayName: 'Sam Cook',
            email: 'cook@shellysbistro.local',
            password: 'cook-password',
            roles: const <StaffRole>[StaffRole.cook],
          );
          final packager = await _insertStaff(
            harness,
            displayName: 'Pat Packager',
            email: 'packager@shellysbistro.local',
            password: 'packager-password',
            roles: const <StaffRole>[StaffRole.packager],
          );
          final driver = await _insertStaff(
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

          // Cook run (no default station -> visible to Kitchen via Cook role)
          await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Kitchen Line Run',
              assignedRoles: <StaffRole>[StaffRole.cook],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '11:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Stock sauces',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // Packager run (visible to Packaging Station via Packager role)
          await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: const CreateChecklistTemplateRequest(
              title: 'Packaging Counter Run',
              assignedRoles: <StaffRole>[StaffRole.packager],
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '11:00',
              items: <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Verify catering labels',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // Driver-only run pinned to Packaging Station via defaultStationId ->
          // visible to Driver, Admin/Manager, AND Packaging Station!
          await _createTemplate(
            harness,
            adminToken: admin.accessToken,
            request: CreateChecklistTemplateRequest(
              title: 'Dispatch Handoff Check',
              assignedRoles: const <StaffRole>[StaffRole.driver],
              defaultStationId: packagingStation.station.id,
              scheduleType: ChecklistScheduleType.daily,
              openTime: '08:00',
              dueTime: '11:00',
              items: const <ChecklistTemplateItemInput>[
                ChecklistTemplateItemInput(
                  label: 'Check insulated bags',
                  itemType: ChecklistItemType.checkbox,
                ),
              ],
            ),
          );

          // Admin & Manager see all 3 runs.
          final adminRuns = await _listRuns(harness, token: admin.accessToken);
          final managerRuns =
              await _listRuns(harness, token: manager.session!.accessToken);
          expect(adminRuns.runs, hasLength(3));
          expect(managerRuns.runs, hasLength(3));

          final kitchenRunId = adminRuns.runs
              .firstWhere((r) => r.title == 'Kitchen Line Run')
              .id;
          final packagingRunId = adminRuns.runs
              .firstWhere((r) => r.title == 'Packaging Counter Run')
              .id;
          final dispatchRunId = adminRuns.runs
              .firstWhere((r) => r.title == 'Dispatch Handoff Check')
              .id;

          // Individual Cook sees only Kitchen Line Run.
          final cookRuns =
              await _listRuns(harness, token: cook.session!.accessToken);
          expect(
            cookRuns.runs.map((r) => r.title).toList(),
            equals(<String>['Kitchen Line Run']),
          );
          final cookForbiddenDetail = await harness.httpClient.get(
            harness.uri(checklistRunPath(packagingRunId)),
            headers: <String, String>{
              'authorization': 'Bearer ${cook.session!.accessToken}',
            },
          );
          expect(cookForbiddenDetail.statusCode, HttpStatus.forbidden);

          // Individual Packager sees only Packaging Counter Run.
          final packagerRuns =
              await _listRuns(harness, token: packager.session!.accessToken);
          expect(
            packagerRuns.runs.map((r) => r.title).toList(),
            equals(<String>['Packaging Counter Run']),
          );

          // Individual Driver sees only Dispatch Handoff Check.
          final driverRuns =
              await _listRuns(harness, token: driver.session!.accessToken);
          expect(
            driverRuns.runs.map((r) => r.title).toList(),
            equals(<String>['Dispatch Handoff Check']),
          );

          // Kitchen Station sees Kitchen Line Run (view role Cook) and gets
          // 403 on Packaging Counter Run.
          final kitchenStationRuns = await _listRuns(
            harness,
            token: kitchenStation.deviceToken,
          );
          expect(
            kitchenStationRuns.runs.map((r) => r.title).toList(),
            equals(<String>['Kitchen Line Run']),
          );
          final kitchenDetailOk = await _getRunDetail(
            harness,
            token: kitchenStation.deviceToken,
            runId: kitchenRunId,
          );
          expect(kitchenDetailOk.run.title, equals('Kitchen Line Run'));
          final kitchenForbiddenDetail = await harness.httpClient.get(
            harness.uri(checklistRunPath(packagingRunId)),
            headers: <String, String>{
              'authorization': 'Bearer ${kitchenStation.deviceToken}',
            },
          );
          expect(kitchenForbiddenDetail.statusCode, HttpStatus.forbidden);

          // Packaging Station sees BOTH Packaging Counter Run (view role
          // Packager) AND Dispatch Handoff Check (default_station_id match)!
          final packagingStationRuns = await _listRuns(
            harness,
            token: packagingStation.deviceToken,
          );
          expect(
            packagingStationRuns.runs.map((r) => r.title),
            unorderedEquals(<String>[
              'Packaging Counter Run',
              'Dispatch Handoff Check',
            ]),
          );
          final dispatchDetailOk = await _getRunDetail(
            harness,
            token: packagingStation.deviceToken,
            runId: dispatchRunId,
          );
          expect(dispatchDetailOk.run.title, equals('Dispatch Handoff Check'));

          // Advance to Tuesday 2026-07-07 09:00 local -> Manager can browse
          // Monday (2026-07-06) runs via ?date=2026-07-06, and invalid dates
          // return 400 validation_error.
          harness.clock.set(DateTime.utc(2026, 7, 7, 14));
          final managerTue = await _loginAdmin(harness);
          final mondayHistorical = await _listRuns(
            harness,
            token: managerTue.accessToken,
            date: '2026-07-06',
          );
          expect(mondayHistorical.date, equals('2026-07-06'));
          expect(mondayHistorical.todayDate, equals('2026-07-07'));
          expect(mondayHistorical.runs, hasLength(3));
          // All Monday open runs have now transitioned to overdue!
          expect(
            mondayHistorical.runs.every(
              (r) => r.status == ChecklistRunStatus.overdue,
            ),
            isTrue,
          );

          final invalidDateResp = await harness.httpClient.get(
            harness.uri('$checklistRunsPath?date=2026-02-30'),
            headers: <String, String>{
              'authorization': 'Bearer ${managerTue.accessToken}',
            },
          );
          expect(invalidDateResp.statusCode, HttpStatus.badRequest);
          expect(
            ApiErrorEnvelope.fromJson(
              jsonDecode(invalidDateResp.body) as Map<String, Object?>,
            ).error.code,
            equals(ApiErrorCodes.validationError),
          );
        },
      );
    },
  );
}
