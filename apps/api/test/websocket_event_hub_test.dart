import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

Future<StationSession> _createAndPairStation(
  ApiTestHarness harness, {
  required String adminAccessToken,
  required String name,
}) async {
  final createResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations'),
    headers: <String, String>{
      'content-type': 'application/json',
      'authorization': 'Bearer $adminAccessToken',
    },
    body: jsonEncode(
      CreateStationRequest(
        name: name,
        defaultView: StationDefaultView.kitchen,
      ).toJson(),
    ),
  );
  expect(createResp.statusCode, HttpStatus.created);
  final station = StationSummary.fromJson(
    jsonDecode(createResp.body) as Map<String, Object?>,
  );

  final codeResp = await harness.httpClient.post(
    harness.uri('/api/v1/admin/stations/${station.id}/pairing_code'),
    headers: <String, String>{
      'authorization': 'Bearer $adminAccessToken',
    },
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

class _TestWsClient {
  _TestWsClient._(this._channel) {
    _subscription = _channel.stream.listen(
      (raw) {
        final decoded = jsonDecode(raw as String) as Map<String, Object?>;
        _messages.add(RealtimeServerMessage.fromJson(decoded));
      },
      onDone: () {
        if (!_doneCompleter.isCompleted) {
          _doneCompleter.complete();
        }
      },
      onError: (_, __) {
        if (!_doneCompleter.isCompleted) {
          _doneCompleter.complete();
        }
      },
    );
  }

  final IOWebSocketChannel _channel;
  final StreamController<RealtimeServerMessage> _messages =
      StreamController<RealtimeServerMessage>.broadcast();
  final Completer<void> _doneCompleter = Completer<void>();
  late final StreamSubscription<Object?> _subscription;

  static Future<_TestWsClient> connect(
    ApiTestHarness harness, {
    String? bearerToken,
    String? queryToken,
  }) async {
    final uri = harness.wsUri(
      realtimeEventsPath,
      queryParameters: queryToken == null
          ? null
          : <String, String>{realtimeAuthTokenQueryParam: queryToken},
    );
    final channel = IOWebSocketChannel.connect(
      uri,
      headers: bearerToken == null
          ? null
          : <String, Object>{'authorization': 'Bearer $bearerToken'},
    );
    await channel.ready;
    return _TestWsClient._(channel);
  }

  Stream<RealtimeServerMessage> get messages => _messages.stream;

  Future<void> get done => _doneCompleter.future;

  int? get closeCode => _channel.closeCode;

  void send(RealtimeClientMessage message) {
    _channel.sink.add(jsonEncode(message.toJson()));
  }

  void sendRaw(String raw) {
    _channel.sink.add(raw);
  }

  Future<RealtimeServerMessage> nextMessage({
    Duration timeout = const Duration(seconds: 3),
  }) {
    return _messages.stream.first.timeout(timeout);
  }

  Future<void> close() async {
    await _channel.sink.close();
    await _subscription.cancel();
    if (!_messages.isClosed) {
      await _messages.close();
    }
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for condition.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late ApiTestHarness harness;

  setUpAll(() async {
    harness = await ApiTestHarness.start();
  });

  setUp(() async {
    await harness.resetState();
    harness.clock.set(DateTime.utc(2026, 12, 9, 18));
  });

  tearDownAll(() async {
    await harness.dispose();
  });

  group('WebSocket Event Hub (Seam 1: live Dart Frog + PostgreSQL)', () {
    test(
      'rejects missing, invalid, expired, deactivated, and revoked credentials '
      'before upgrading to WebSocket',
      () async {
        // Missing token -> 401 unauthenticated.
        final missingResp = await harness.httpClient.get(
          harness.uri(realtimeEventsPath),
        );
        expect(missingResp.statusCode, HttpStatus.unauthorized);
        final missingEnv = ApiErrorEnvelope.fromJson(
          jsonDecode(missingResp.body) as Map<String, Object?>,
        );
        expect(missingEnv.error.code, ApiErrorCodes.unauthenticated);

        // Wrong HTTP method -> 405 method_not_allowed.
        final postResp = await harness.httpClient.post(
          harness.uri(realtimeEventsPath),
        );
        expect(postResp.statusCode, HttpStatus.methodNotAllowed);

        // Invalid token -> 401 unauthenticated.
        final invalidResp = await harness.httpClient.get(
          harness.uri(realtimeEventsPath),
          headers: const <String, String>{
            'authorization': 'Bearer not-a-valid-token',
          },
        );
        expect(invalidResp.statusCode, HttpStatus.unauthorized);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(invalidResp.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.unauthenticated,
        );

        // Real WebSocket client handshake with invalid token fails cleanly.
        await expectLater(
          () => _TestWsClient.connect(harness, bearerToken: 'invalid-jwt'),
          throwsA(isA<Exception>()),
        );

        // Expired individual JWT -> 401 token_expired.
        final adminSession = await _loginAdmin(harness);
        final stationSession = await _createAndPairStation(
          harness,
          adminAccessToken: adminSession.accessToken,
          name: 'Main Kitchen',
        );

        // Revoke the Station -> 401 token_revoked.
        final revokeResp = await harness.httpClient.post(
          harness.uri(
            '/api/v1/admin/stations/${stationSession.station.id}/revoke',
          ),
          headers: <String, String>{
            'authorization': 'Bearer ${adminSession.accessToken}',
          },
        );
        expect(revokeResp.statusCode, HttpStatus.ok);

        final revokedStationResp = await harness.httpClient.get(
          harness.uri(realtimeEventsPath),
          headers: <String, String>{
            'authorization': 'Bearer ${stationSession.deviceToken}',
          },
        );
        expect(revokedStationResp.statusCode, HttpStatus.unauthorized);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(revokedStationResp.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.tokenRevoked,
        );

        // Advance clock past access token TTL -> 401 token_expired.
        harness.clock.advance(const Duration(minutes: 20));
        final expiredJwtResp = await harness.httpClient.get(
          harness.uri(realtimeEventsPath),
          headers: <String, String>{
            'authorization': 'Bearer ${adminSession.accessToken}',
          },
        );
        expect(expiredJwtResp.statusCode, HttpStatus.unauthorized);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(expiredJwtResp.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.tokenExpired,
        );

        // Fresh login, then deactivate Staff Member -> 401 staff_deactivated.
        final freshAdmin = await _loginAdmin(harness);
        await harness.dependencies.pool.execute(
          Sql.named('''
            UPDATE staff_members
            SET is_active = FALSE
            WHERE id = @id
          '''),
          parameters: <String, Object?>{'id': freshAdmin.staffMember.id},
        );

        final deactivatedResp = await harness.httpClient.get(
          harness.uri(realtimeEventsPath),
          headers: <String, String>{
            'authorization': 'Bearer ${freshAdmin.accessToken}',
          },
        );
        expect(deactivatedResp.statusCode, HttpStatus.unauthorized);
        expect(
          ApiErrorEnvelope.fromJson(
            jsonDecode(deactivatedResp.body) as Map<String, Object?>,
          ).error.code,
          ApiErrorCodes.staffDeactivated,
        );

        expect(harness.dependencies.eventHub.connectionCount, 0);
        expect(harness.dependencies.eventHub.totalSubscriptionCount, 0);
      },
    );

    test(
      'accepts individual and Station handshakes (header & query token), '
      'isolates topic fan-out via EventBroadcaster, supports unsubscribe, '
      'responds to heartbeats, and surfaces validation errors on bad frames',
      () async {
        final adminSession = await _loginAdmin(harness);
        final stationSession = await _createAndPairStation(
          harness,
          adminAccessToken: adminSession.accessToken,
          name: 'Main Kitchen',
        );

        // Individual connects via Authorization header; Station via query token
        // (matching browser WebSocket behavior).
        final individualClient = await _TestWsClient.connect(
          harness,
          bearerToken: adminSession.accessToken,
        );
        addTearDown(individualClient.close);

        final stationClient = await _TestWsClient.connect(
          harness,
          queryToken: stationSession.deviceToken,
        );
        addTearDown(stationClient.close);

        expect(harness.dependencies.eventHub.connectionCount, 2);

        // Subscribe individual to orders + alerts; station to checklists +
        // alerts.
        final individualSubAckFuture = individualClient.nextMessage();
        individualClient.send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.orders, EventTopic.alerts],
          ),
        );
        expect(
          await individualSubAckFuture,
          equals(
            const SubscribedMessage(
              topics: <EventTopic>[EventTopic.orders, EventTopic.alerts],
            ),
          ),
        );

        final stationSubAckFuture = stationClient.nextMessage();
        stationClient.send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.checklists, EventTopic.alerts],
          ),
        );
        expect(
          await stationSubAckFuture,
          equals(
            const SubscribedMessage(
              topics: <EventTopic>[EventTopic.checklists, EventTopic.alerts],
            ),
          ),
        );

        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.orders),
          1,
        );
        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.checklists),
          1,
        );
        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.alerts),
          2,
        );

        // Collect events on both clients to verify topic isolation.
        final individualEvents = <RealtimeEventEnvelope>[];
        final stationEvents = <RealtimeEventEnvelope>[];
        final indSub = individualClient.messages.listen((msg) {
          if (msg is EventServerMessage) individualEvents.add(msg.event);
        });
        final stnSub = stationClient.messages.listen((msg) {
          if (msg is EventServerMessage) stationEvents.add(msg.event);
        });
        addTearDown(indSub.cancel);
        addTearDown(stnSub.cancel);

        final broadcaster = harness.dependencies.eventBroadcaster;

        // Publish checklists event -> station only.
        final checklistEvent = broadcaster.publish(
          topic: EventTopic.checklists,
          eventType: 'checklist.item_checked',
          payload: const <String, Object?>{'runId': 'run-1', 'itemId': 'i-1'},
        );
        // Publish orders event -> individual only.
        final orderEvent = broadcaster.publish(
          topic: EventTopic.orders,
          eventType: 'catering_order.updated',
          payload: const <String, Object?>{'orderId': 'ord-9', 'guests': 35},
        );
        // Publish alerts event -> both.
        final alertEvent = broadcaster.publish(
          topic: EventTopic.alerts,
          eventType: 'checklist.overdue',
          payload: const <String, Object?>{'runId': 'run-2'},
        );
        // Publish trips event (no subscribers) -> neither.
        broadcaster.publish(
          topic: EventTopic.trips,
          eventType: 'trip.started',
          payload: const <String, Object?>{'tripId': 'trip-1'},
        );

        await _waitUntil(
          () => individualEvents.length == 2 && stationEvents.length == 2,
        );
        // Brief pause to confirm no stray cross-topic messages arrive.
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(
          individualEvents,
          equals(<RealtimeEventEnvelope>[orderEvent, alertEvent]),
        );
        expect(
          stationEvents,
          equals(<RealtimeEventEnvelope>[checklistEvent, alertEvent]),
        );

        // Unsubscribe individual from alerts -> next alert goes only to
        // station.
        final unsubAckFuture = individualClient.nextMessage();
        individualClient.send(
          const UnsubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.alerts],
          ),
        );
        expect(
          await unsubAckFuture,
          equals(
            const UnsubscribedMessage(
              topics: <EventTopic>[EventTopic.alerts],
            ),
          ),
        );
        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.alerts),
          1,
        );

        final secondAlert = broadcaster.publish(
          topic: EventTopic.alerts,
          eventType: 'variance.logged',
          payload: const <String, Object?>{'varianceId': 'var-1'},
        );
        await _waitUntil(() => stationEvents.length == 3);
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(stationEvents.last, equals(secondAlert));
        expect(individualEvents.length, 2);

        // Heartbeat ping -> pong carrying server UTC clock timestamp.
        harness.clock.advance(const Duration(seconds: 25));
        final pongFuture = stationClient.nextMessage();
        stationClient.send(PingMessage(timestampUtc: harness.clock.nowUtc()));
        expect(
          await pongFuture,
          equals(PongMessage(timestampUtc: harness.clock.nowUtc())),
        );

        // Malformed frame returns structured error without dropping socket.
        final errorFuture = stationClient.nextMessage();
        stationClient.sendRaw('{"type":"subscribe","topics":["not_a_topic"]}');
        final errorFrame = await errorFuture;
        expect(errorFrame, isA<RealtimeErrorMessage>());
        expect(
          (errorFrame as RealtimeErrorMessage).error.code,
          ApiErrorCodes.validationError,
        );
        expect(harness.dependencies.eventHub.connectionCount, 2);
      },
    );

    test(
      'cleanly drops disconnected clients, proactively disconnects revoked '
      'Stations, and drops expired individual sessions on heartbeat without '
      'leaking subscriptions',
      () async {
        final adminSession = await _loginAdmin(harness);
        final stationSession = await _createAndPairStation(
          harness,
          adminAccessToken: adminSession.accessToken,
          name: 'Packaging Station',
        );

        final individualClient = await _TestWsClient.connect(
          harness,
          bearerToken: adminSession.accessToken,
        );
        final stationClient = await _TestWsClient.connect(
          harness,
          bearerToken: stationSession.deviceToken,
        );

        final indSubAck = individualClient.nextMessage();
        individualClient.send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.packaging, EventTopic.trips],
          ),
        );
        await indSubAck;

        final stnSubAck = stationClient.nextMessage();
        stationClient.send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.packaging, EventTopic.alerts],
          ),
        );
        await stnSubAck;

        expect(harness.dependencies.eventHub.connectionCount, 2);
        expect(harness.dependencies.eventHub.totalSubscriptionCount, 4);

        // 1) Admin revokes Station -> Station socket receives token_revoked
        // error, closes with 4001, and its subscriptions are cleaned up.
        final stationRevokeErrorFuture = stationClient.nextMessage();
        final revokeResp = await harness.httpClient.post(
          harness.uri(
            '/api/v1/admin/stations/${stationSession.station.id}/revoke',
          ),
          headers: <String, String>{
            'authorization': 'Bearer ${adminSession.accessToken}',
          },
        );
        expect(revokeResp.statusCode, HttpStatus.ok);

        final revokeMsg = await stationRevokeErrorFuture;
        expect(revokeMsg, isA<RealtimeErrorMessage>());
        expect(
          (revokeMsg as RealtimeErrorMessage).error.code,
          ApiErrorCodes.tokenRevoked,
        );
        await stationClient.done.timeout(const Duration(seconds: 3));
        expect(stationClient.closeCode, realtimeAuthRevokedCloseCode);

        await _waitUntil(
          () => harness.dependencies.eventHub.connectionCount == 1,
        );
        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.alerts),
          0,
        );
        expect(
          harness.dependencies.eventHub.subscriberCount(EventTopic.packaging),
          1,
        );

        // 2) Individual JWT expires while connected -> next heartbeat drops
        // the session with token_expired and clears remaining subscriptions.
        harness.clock.advance(const Duration(minutes: 20));
        final expiredErrorFuture = individualClient.nextMessage();
        individualClient.send(const PingMessage());

        final expiredMsg = await expiredErrorFuture;
        expect(expiredMsg, isA<RealtimeErrorMessage>());
        expect(
          (expiredMsg as RealtimeErrorMessage).error.code,
          ApiErrorCodes.tokenExpired,
        );
        await individualClient.done.timeout(const Duration(seconds: 3));
        expect(individualClient.closeCode, realtimeAuthRevokedCloseCode);

        await _waitUntil(
          () =>
              harness.dependencies.eventHub.connectionCount == 0 &&
              harness.dependencies.eventHub.totalSubscriptionCount == 0,
        );

        // 3) Normal client-initiated disconnect cleans up all subscriptions.
        final freshAdmin = await _loginAdmin(harness);
        final client3 = await _TestWsClient.connect(
          harness,
          bearerToken: freshAdmin.accessToken,
        );
        final ack3 = client3.nextMessage();
        client3.send(
          const SubscribeTopicsMessage(
            topics: <EventTopic>[EventTopic.checklists, EventTopic.orders],
          ),
        );
        await ack3;
        expect(harness.dependencies.eventHub.connectionCount, 1);
        expect(harness.dependencies.eventHub.totalSubscriptionCount, 2);

        await client3.close();
        await _waitUntil(
          () =>
              harness.dependencies.eventHub.connectionCount == 0 &&
              harness.dependencies.eventHub.totalSubscriptionCount == 0,
        );
      },
    );
  });
}
