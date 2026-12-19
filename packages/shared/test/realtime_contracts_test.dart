import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('EventTopic', () {
    test('defines all five canonical topics with wire values and names', () {
      expect(
        EventTopic.values.map((topic) => topic.wireValue).toList(),
        equals(<String>[
          'checklists',
          'orders',
          'packaging',
          'trips',
          'alerts',
        ]),
      );

      for (final topic in EventTopic.values) {
        expect(EventTopic.fromWireValue(topic.wireValue), equals(topic));
        expect(
          EventTopic.tryFromWireValue(' ${topic.wireValue.toUpperCase()} '),
          equals(topic),
        );
      }

      expect(EventTopic.tryFromWireValue('unknown'), isNull);
      expect(
        () => EventTopic.fromWireValue('unknown'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RealtimeEventEnvelope', () {
    test('round-trips through JSON preserving UTC timestamp and nested payload',
        () {
      final localTime = DateTime.utc(2026, 12, 9, 18, 30, 15);
      final original = RealtimeEventEnvelope(
        id: 'evt-1234',
        topic: EventTopic.packaging,
        eventType: 'pack_list.updated',
        timestampUtc: localTime,
        payload: const <String, Object?>{
          'orderId': 'ord-42',
          'deltaGrams': 180,
          'tags': <Object?>['gluten_free', 'nut_allergy'],
          'meta': <String, Object?>{'urgent': true},
        },
      );

      final encoded = original.toJson();
      expect(encoded['topic'], equals('packaging'));
      expect(encoded['timestampUtc'], equals('2026-12-09T18:30:15.000Z'));

      final decoded = RealtimeEventEnvelope.fromJson(encoded);
      expect(decoded, equals(original));
      expect(decoded.timestampUtc.isUtc, isTrue);
      expect(decoded.hashCode, equals(original.hashCode));
    });

    test('rejects invalid payload or unknown topic', () {
      expect(
        () => RealtimeEventEnvelope.fromJson(const <String, Object?>{
          'id': 'evt-1',
          'topic': 'invalid_topic',
          'eventType': 'test',
          'timestampUtc': '2026-12-09T18:30:15.000Z',
          'payload': <String, Object?>{},
        }),
        throwsA(isA<FormatException>()),
      );

      expect(
        () => RealtimeEventEnvelope.fromJson(const <String, Object?>{
          'id': 'evt-1',
          'topic': 'alerts',
          'eventType': 'test',
          'timestampUtc': '2026-12-09T18:30:15.000Z',
          'payload': 'not-an-object',
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RealtimeClientMessage', () {
    test('round-trips subscribe, unsubscribe, and ping messages', () {
      const subscribe = SubscribeTopicsMessage(
        topics: <EventTopic>[EventTopic.checklists, EventTopic.alerts],
      );
      expect(
        RealtimeClientMessage.fromJson(subscribe.toJson()),
        equals(subscribe),
      );

      const unsubscribe = UnsubscribeTopicsMessage(
        topics: <EventTopic>[EventTopic.trips],
      );
      expect(
        RealtimeClientMessage.fromJson(unsubscribe.toJson()),
        equals(unsubscribe),
      );

      final pingWithTime = PingMessage(
        timestampUtc: DateTime.utc(2026, 12, 9, 18, 45),
      );
      expect(
        RealtimeClientMessage.fromJson(pingWithTime.toJson()),
        equals(pingWithTime),
      );

      const pingWithoutTime = PingMessage();
      expect(
        RealtimeClientMessage.fromJson(pingWithoutTime.toJson()),
        equals(pingWithoutTime),
      );
    });

    test('rejects unknown client message type and invalid topic arrays', () {
      expect(
        () => RealtimeClientMessage.fromJson(const <String, Object?>{
          'type': 'bogus',
        }),
        throwsA(isA<FormatException>()),
      );

      expect(
        () => RealtimeClientMessage.fromJson(const <String, Object?>{
          'type': RealtimeMessageTypes.subscribe,
          'topics': 'checklists',
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RealtimeServerMessage', () {
    test('round-trips subscribed, unsubscribed, pong, event, and error frames',
        () {
      const subscribed = SubscribedMessage(
        topics: <EventTopic>[EventTopic.orders, EventTopic.packaging],
      );
      expect(
        RealtimeServerMessage.fromJson(subscribed.toJson()),
        equals(subscribed),
      );

      const unsubscribed = UnsubscribedMessage(
        topics: <EventTopic>[EventTopic.orders],
      );
      expect(
        RealtimeServerMessage.fromJson(unsubscribed.toJson()),
        equals(unsubscribed),
      );

      final pong = PongMessage(
        timestampUtc: DateTime.utc(2026, 12, 9, 19),
      );
      expect(
        RealtimeServerMessage.fromJson(pong.toJson()),
        equals(pong),
      );

      final eventFrame = EventServerMessage(
        event: RealtimeEventEnvelope(
          id: 'evt-99',
          topic: EventTopic.alerts,
          eventType: 'checklist.overdue',
          timestampUtc: DateTime.utc(2026, 12, 9, 19, 1),
          payload: const <String, Object?>{'runId': 'run-1'},
        ),
      );
      expect(
        RealtimeServerMessage.fromJson(eventFrame.toJson()),
        equals(eventFrame),
      );

      const errorFrame = RealtimeErrorMessage(
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Unknown topic.',
          details: <String, Object?>{'topic': 'bogus'},
        ),
      );
      expect(
        RealtimeServerMessage.fromJson(errorFrame.toJson()),
        equals(errorFrame),
      );
    });

    test('rejects unknown server message types', () {
      expect(
        () => RealtimeServerMessage.fromJson(const <String, Object?>{
          'type': 'mystery',
        }),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RealtimeEventTypes', () {
    test(
        'defines canonical Sprint 1 checklist and alert wire event types and '
        'round-trips them inside RealtimeEventEnvelope', () {
      const expectedEventTypes = <String, String>{
        'checklistRunCreated': 'checklist.run_created',
        'checklistRunUpdated': 'checklist.run_updated',
        'checklistRunOverdue': 'checklist.run_overdue',
        'checklistItemUpdated': 'checklist.item_updated',
        'alertMeasurementOutOfRange': 'alert.measurement_out_of_range',
      };

      const actualEventTypes = <String, String>{
        'checklistRunCreated': RealtimeEventTypes.checklistRunCreated,
        'checklistRunUpdated': RealtimeEventTypes.checklistRunUpdated,
        'checklistRunOverdue': RealtimeEventTypes.checklistRunOverdue,
        'checklistItemUpdated': RealtimeEventTypes.checklistItemUpdated,
        'alertMeasurementOutOfRange':
            RealtimeEventTypes.alertMeasurementOutOfRange,
      };

      expect(actualEventTypes, equals(expectedEventTypes));

      for (final entry in actualEventTypes.entries) {
        final topic = entry.key == 'alertMeasurementOutOfRange'
            ? EventTopic.alerts
            : EventTopic.checklists;
        final envelope = RealtimeEventEnvelope(
          id: 'evt-${entry.key}',
          topic: topic,
          eventType: entry.value,
          timestampUtc: DateTime.utc(2026, 12, 9, 19, 30),
          payload: const <String, Object?>{'runId': 'run-1'},
        );
        expect(
          RealtimeEventEnvelope.fromJson(envelope.toJson()),
          equals(envelope),
        );
      }
    });

    test(
        'defines canonical Sprint 2 catering, packaging, variance, and alert '
        'wire event types and round-trips them inside RealtimeEventEnvelope',
        () {
      const expectedEventTypes = <String, String>{
        'orderCreated': 'order.created',
        'orderUpdated': 'order.updated',
        'orderMidFlightEdited': 'order.mid_flight_edited',
        'orderCancelled': 'order.cancelled',
        'orderKitchenReadinessUpdated': 'order.kitchen_readiness_updated',
        'orderPacked': 'order.packed',
        'packItemUpdated': 'pack_item.updated',
        'packItemAdded': 'pack_item.added',
        'packItemRemovalAcknowledged': 'pack_item.removal_acknowledged',
        'varianceCreated': 'variance.created',
        'varianceResolved': 'variance.resolved',
        'alertOrderMidFlightEdited': 'alert.order_mid_flight_edited',
        'alertKitchenDelayEta': 'alert.kitchen_delay_eta',
        'alertVarianceCreated': 'alert.variance_created',
      };

      const actualEventTypes = <String, String>{
        'orderCreated': RealtimeEventTypes.orderCreated,
        'orderUpdated': RealtimeEventTypes.orderUpdated,
        'orderMidFlightEdited': RealtimeEventTypes.orderMidFlightEdited,
        'orderCancelled': RealtimeEventTypes.orderCancelled,
        'orderKitchenReadinessUpdated':
            RealtimeEventTypes.orderKitchenReadinessUpdated,
        'orderPacked': RealtimeEventTypes.orderPacked,
        'packItemUpdated': RealtimeEventTypes.packItemUpdated,
        'packItemAdded': RealtimeEventTypes.packItemAdded,
        'packItemRemovalAcknowledged':
            RealtimeEventTypes.packItemRemovalAcknowledged,
        'varianceCreated': RealtimeEventTypes.varianceCreated,
        'varianceResolved': RealtimeEventTypes.varianceResolved,
        'alertOrderMidFlightEdited':
            RealtimeEventTypes.alertOrderMidFlightEdited,
        'alertKitchenDelayEta': RealtimeEventTypes.alertKitchenDelayEta,
        'alertVarianceCreated': RealtimeEventTypes.alertVarianceCreated,
      };

      expect(actualEventTypes, equals(expectedEventTypes));

      for (final entry in actualEventTypes.entries) {
        final topic = entry.value.startsWith('alert.')
            ? EventTopic.alerts
            : entry.value.startsWith('order.')
                ? EventTopic.orders
                : EventTopic.packaging;
        final envelope = RealtimeEventEnvelope(
          id: 'evt-${entry.key}',
          topic: topic,
          eventType: entry.value,
          timestampUtc: DateTime.utc(2026, 12, 17, 15),
          payload: const <String, Object?>{'orderId': 'order-1'},
        );
        expect(
          RealtimeEventEnvelope.fromJson(envelope.toJson()),
          equals(envelope),
        );
      }
    });

    test(
        'defines canonical Sprint 3 vehicle, condition report, handoff, trip, '
        'and alert wire event types and round-trips them inside '
        'RealtimeEventEnvelope', () {
      const expectedEventTypes = <String, String>{
        'vehicleUpdated': 'vehicle.updated',
        'conditionReportCreated': 'condition_report.created',
        'conditionReportUpdated': 'condition_report.updated',
        'handoffRecorded': 'handoff.recorded',
        'tripCreated': 'trip.created',
        'tripUpdated': 'trip.updated',
        'tripStarted': 'trip.started',
        'tripStopUpdated': 'trip.stop_updated',
        'tripParked': 'trip.parked',
        'tripForceClosed': 'trip.force_closed',
        'tripCancelled': 'trip.cancelled',
        'alertConditionReportCreated': 'alert.condition_report_created',
        'alertVehicleOutOfService': 'alert.vehicle_out_of_service',
      };

      const actualEventTypes = <String, String>{
        'vehicleUpdated': RealtimeEventTypes.vehicleUpdated,
        'conditionReportCreated': RealtimeEventTypes.conditionReportCreated,
        'conditionReportUpdated': RealtimeEventTypes.conditionReportUpdated,
        'handoffRecorded': RealtimeEventTypes.handoffRecorded,
        'tripCreated': RealtimeEventTypes.tripCreated,
        'tripUpdated': RealtimeEventTypes.tripUpdated,
        'tripStarted': RealtimeEventTypes.tripStarted,
        'tripStopUpdated': RealtimeEventTypes.tripStopUpdated,
        'tripParked': RealtimeEventTypes.tripParked,
        'tripForceClosed': RealtimeEventTypes.tripForceClosed,
        'tripCancelled': RealtimeEventTypes.tripCancelled,
        'alertConditionReportCreated':
            RealtimeEventTypes.alertConditionReportCreated,
        'alertVehicleOutOfService': RealtimeEventTypes.alertVehicleOutOfService,
      };

      expect(actualEventTypes, equals(expectedEventTypes));

      for (final entry in actualEventTypes.entries) {
        final topic = entry.value.startsWith('alert.')
            ? EventTopic.alerts
            : entry.value.startsWith('handoff.')
                ? EventTopic.orders
                : EventTopic.trips;
        final envelope = RealtimeEventEnvelope(
          id: 'evt-${entry.key}',
          topic: topic,
          eventType: entry.value,
          timestampUtc: DateTime.utc(2026, 12, 18, 20, 30),
          payload: const <String, Object?>{'tripId': 'trip-1'},
        );
        expect(
          RealtimeEventEnvelope.fromJson(envelope.toJson()),
          equals(envelope),
        );
      }
    });
  });
}
