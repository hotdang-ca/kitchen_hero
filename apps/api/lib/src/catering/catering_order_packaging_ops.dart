part of 'catering_order_service.dart';

/// Packaging execution, Variance management, and Packed completion operations
/// on [CateringOrderService].
extension CateringOrderPackagingOps on CateringOrderService {
  /// Resolves a Pack Item as `packed`, `shorted`, `substituted`, or `waived`.
  ///
  /// Auto-transitions `scheduled` → `in_prep`, clears `needs_update` delta
  /// flags once re-confirmed, creates an open Variance + Manager alert for
  /// non-`packed` resolutions, and automatically closes any open Variance on
  /// that item when re-resolved to `packed`.
  Future<CateringOrderDetail> resolvePackItem({
    required ActingStaffAttribution attribution,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
  }) async {
    _authorizePackagingAction(attribution);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }
    if (!_uuidPattern.hasMatch(packItemId)) {
      throw CateringOrderException.notFound('Pack Item not found.');
    }

    final validationError = validateResolvePackItemRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final nowUtc = _clock().toUtc();
    final trimmedReason = _normalizeOptionalString(request.reason);
    final trimmedSubNote = _normalizeOptionalString(request.substitutionNote);

    final result = await _pool.runTx((session) async {
      final orderRows = await session.execute(
        Sql.named('''
          SELECT order_number, status, client_name
          FROM catering_orders
          WHERE id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (orderRows.isEmpty) {
        throw CateringOrderException.notFound();
      }

      final orderNumber = orderRows.single[0]! as String;
      final currentOrderStatus =
          CateringOrderStatus.fromWireValue(orderRows.single[1]! as String);
      final clientName = orderRows.single[2]! as String;
      if (currentOrderStatus != CateringOrderStatus.scheduled &&
          currentOrderStatus != CateringOrderStatus.inPrep) {
        throw CateringOrderException.orderNotEditable(
          'Pack Items can only be resolved on scheduled or in_prep Catering '
          'Orders.',
        );
      }

      final itemRows = await session.execute(
        Sql.named('''
          SELECT component_name, status
          FROM pack_items
          WHERE id = @packItemId AND catering_order_id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'packItemId': TypedValue(Type.uuid, packItemId),
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (itemRows.isEmpty) {
        throw CateringOrderException.notFound('Pack Item not found.');
      }

      final componentName = itemRows.single[0]! as String;
      final previousItemStatus =
          PackItemStatus.fromWireValue(itemRows.single[1]! as String);
      if (previousItemStatus == PackItemStatus.removed) {
        throw CateringOrderException.conflict(
          'Removed Pack Items must be acknowledged rather than packed.',
        );
      }

      final nextOrderStatus =
          currentOrderStatus == CateringOrderStatus.scheduled
              ? CateringOrderStatus.inPrep
              : currentOrderStatus;

      await session.execute(
        Sql.named('''
          UPDATE pack_items
          SET status = @status,
              previous_quantity = NULL,
              delta_quantity = NULL,
              previous_summary = NULL,
              is_mid_flight_addition = FALSE,
              updated_by_staff_id = @actorId,
              updated_by_station_id = @stationId,
              updated_at = @nowUtc
          WHERE id = @packItemId AND catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'packItemId': TypedValue(Type.uuid, packItemId),
          'orderId': TypedValue(Type.uuid, orderId),
          'status': request.status.wireValue,
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
          'nowUtc': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = @nextStatus,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'nextStatus': nextOrderStatus.wireValue,
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      String? createdVarianceId;
      final autoClosedVarianceIds = <String>[];

      if (request.status == PackItemStatus.packed) {
        final closedRows = await session.execute(
          Sql.named('''
            UPDATE variances
            SET status = 'resolved',
                resolved_by_staff_id = @actorId,
                resolved_at = @nowUtc,
                resolution_note = 'Auto-closed when Pack Item was re-resolved '
                  'to packed.',
                updated_at = @nowUtc
            WHERE catering_order_id = @orderId
              AND pack_item_id = @packItemId
              AND status IN ('open', 'acknowledged')
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, orderId),
            'packItemId': TypedValue(Type.uuid, packItemId),
            'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
            'nowUtc': nowUtc,
          },
        );
        for (final row in closedRows) {
          autoClosedVarianceIds.add(row[0]! as String);
        }
      } else {
        final varianceType = VarianceType.fromPackItemStatus(request.status)!;
        await session.execute(
          Sql.named('''
            UPDATE variances
            SET status = 'resolved',
                resolved_by_staff_id = @actorId,
                resolved_at = @nowUtc,
                resolution_note = 'Superseded by updated Pack Item resolution.',
                updated_at = @nowUtc
            WHERE catering_order_id = @orderId
              AND pack_item_id = @packItemId
              AND status IN ('open', 'acknowledged')
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, orderId),
            'packItemId': TypedValue(Type.uuid, packItemId),
            'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
            'nowUtc': nowUtc,
          },
        );
        final inserted = await session.execute(
          Sql.named('''
            INSERT INTO variances (
              catering_order_id,
              pack_item_id,
              variance_type,
              reason,
              substitution_note,
              staff_member_id,
              station_id,
              status,
              created_at,
              updated_at
            )
            VALUES (
              @orderId,
              @packItemId,
              @varianceType,
              @reason,
              @substitutionNote,
              @actorId,
              @stationId,
              'open',
              @nowUtc,
              @nowUtc
            )
            RETURNING id
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, orderId),
            'packItemId': TypedValue(Type.uuid, packItemId),
            'varianceType': varianceType.wireValue,
            'reason': trimmedReason,
            'substitutionNote': trimmedSubNote,
            'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
            'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
            'nowUtc': nowUtc,
          },
        );
        createdVarianceId = inserted.single[0]! as String;
      }

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.packItemUpdated,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: request.status == PackItemStatus.packed
            ? 'Marked "$componentName" packed on $orderNumber.'
            : 'Marked "$componentName" ${request.status.wireValue} on '
                '$orderNumber: $trimmedReason',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'packItemId': packItemId,
          'componentName': componentName,
          'previousStatus': previousItemStatus.wireValue,
          'status': request.status.wireValue,
          if (trimmedReason != null) 'reason': trimmedReason,
          if (trimmedSubNote != null) 'substitutionNote': trimmedSubNote,
          if (createdVarianceId != null) 'varianceId': createdVarianceId,
          if (autoClosedVarianceIds.isNotEmpty)
            'autoClosedVarianceIds': autoClosedVarianceIds,
        },
        createdAtUtc: nowUtc,
      );

      final detail = (await _loadOrderDetail(session, orderId))!;
      return (
        detail: detail,
        orderNumber: orderNumber,
        clientName: clientName,
        componentName: componentName,
        createdVarianceId: createdVarianceId,
        autoClosedVarianceIds: autoClosedVarianceIds,
      );
    });

    final detail = result.detail;
    final packPayload = <String, Object?>{
      'orderId': detail.order.id,
      'orderNumber': result.orderNumber,
      'clientName': result.clientName,
      'orderStatus': detail.order.status.wireValue,
      'packItemId': packItemId,
      'componentName': result.componentName,
      'status': request.status.wireValue,
      'actorStaffMemberId': attribution.actingStaffMemberId,
      if (attribution.stationId != null) 'stationId': attribution.stationId,
      'updatedAtUtc': nowUtc.toIso8601String(),
    };
    _eventBroadcaster
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.packItemUpdated,
        payload: packPayload,
      )
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.packItemUpdated,
        payload: packPayload,
      );

    if (result.createdVarianceId != null) {
      final variancePayload = <String, Object?>{
        'varianceId': result.createdVarianceId,
        'orderId': detail.order.id,
        'orderNumber': result.orderNumber,
        'clientName': result.clientName,
        'packItemId': packItemId,
        'componentName': result.componentName,
        'varianceType': request.status.wireValue,
        'reason': trimmedReason,
        if (trimmedSubNote != null) 'substitutionNote': trimmedSubNote,
        'actorStaffMemberId': attribution.actingStaffMemberId,
        if (attribution.stationId != null) 'stationId': attribution.stationId,
        'createdAtUtc': nowUtc.toIso8601String(),
      };
      _eventBroadcaster
        ..publish(
          topic: EventTopic.packaging,
          eventType: RealtimeEventTypes.varianceCreated,
          payload: variancePayload,
        )
        ..publish(
          topic: EventTopic.orders,
          eventType: RealtimeEventTypes.varianceCreated,
          payload: variancePayload,
        )
        ..publish(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.alertVarianceCreated,
          payload: variancePayload,
        );
    }

    for (final closedId in result.autoClosedVarianceIds) {
      final closedPayload = <String, Object?>{
        'varianceId': closedId,
        'orderId': detail.order.id,
        'orderNumber': result.orderNumber,
        'packItemId': packItemId,
        'status': VarianceStatus.resolved.wireValue,
        'autoClosed': true,
        'resolvedAtUtc': nowUtc.toIso8601String(),
      };
      _eventBroadcaster
        ..publish(
          topic: EventTopic.packaging,
          eventType: RealtimeEventTypes.varianceResolved,
          payload: closedPayload,
        )
        ..publish(
          topic: EventTopic.orders,
          eventType: RealtimeEventTypes.varianceResolved,
          payload: closedPayload,
        );
    }

    return detail;
  }

  /// Lists all Variances recorded on [orderId] (individual Manager or Admin
  /// session enforced by route middleware).
  Future<List<CateringVariance>> listOrderVariances({
    required String orderId,
  }) async {
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    return _pool.run((session) async {
      final exists = await session.execute(
        Sql.named('SELECT 1 FROM catering_orders WHERE id = @orderId'),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (exists.isEmpty) {
        throw CateringOrderException.notFound();
      }
      return _loadVariances(session, orderId);
    });
  }

  /// Acknowledges or resolves a Variance on [orderId] (individual Manager or
  /// Admin session enforced by route middleware).
  Future<CateringVariance> updateOrderVariance({
    required String actorStaffMemberId,
    required String orderId,
    required String varianceId,
    required UpdateVarianceRequest request,
  }) async {
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }
    if (!_uuidPattern.hasMatch(varianceId)) {
      throw CateringOrderException.notFound('Variance not found.');
    }

    final validationError = validateUpdateVarianceRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final nowUtc = _clock().toUtc();
    final trimmedNote = _normalizeOptionalString(request.resolutionNote);

    final result = await _pool.runTx((session) async {
      final orderRows = await session.execute(
        Sql.named('''
          SELECT order_number
          FROM catering_orders
          WHERE id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (orderRows.isEmpty) {
        throw CateringOrderException.notFound();
      }
      final orderNumber = orderRows.single[0]! as String;

      final existingRows = await session.execute(
        Sql.named('''
          SELECT id, pack_item_id, handoff_id, variance_type
          FROM variances
          WHERE id = @varianceId AND catering_order_id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'varianceId': TypedValue(Type.uuid, varianceId),
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (existingRows.isEmpty) {
        throw CateringOrderException.notFound('Variance not found.');
      }

      final packItemId = existingRows.single[1] as String?;
      final handoffId = existingRows.single[2] as String?;
      final varianceType = existingRows.single[3]! as String;

      final resolvedAtUtc =
          request.status == VarianceStatus.resolved ? nowUtc : null;

      await session.execute(
        Sql.named('''
          UPDATE variances
          SET status = @status,
              resolved_by_staff_id = @actorId,
              resolved_at = @resolvedAtUtc,
              resolution_note = @resolutionNote,
              updated_at = @nowUtc
          WHERE id = @varianceId AND catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'varianceId': TypedValue(Type.uuid, varianceId),
          'orderId': TypedValue(Type.uuid, orderId),
          'status': request.status.wireValue,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'resolvedAtUtc': resolvedAtUtc,
          'resolutionNote': trimmedNote,
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.varianceResolved,
        actorStaffMemberId: actorStaffMemberId,
        summary: 'Marked $varianceType Variance ${request.status.wireValue} on '
            '$orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'varianceId': varianceId,
          if (packItemId != null) 'packItemId': packItemId,
          if (handoffId != null) 'handoffId': handoffId,
          'status': request.status.wireValue,
          if (trimmedNote != null) 'resolutionNote': trimmedNote,
        },
        createdAtUtc: nowUtc,
      );

      final variances = await _loadVariances(
        session,
        orderId,
        varianceId: varianceId,
      );
      return (variance: variances.single, orderNumber: orderNumber);
    });

    final variance = result.variance;
    final payload = <String, Object?>{
      'varianceId': variance.id,
      'orderId': orderId,
      'orderNumber': result.orderNumber,
      'scope': variance.scope.wireValue,
      if (variance.packItemId != null) 'packItemId': variance.packItemId,
      if (variance.handoffId != null) 'handoffId': variance.handoffId,
      'status': variance.status.wireValue,
      'resolvedByStaffId': actorStaffMemberId,
      if (trimmedNote != null) 'resolutionNote': trimmedNote,
      'resolvedAtUtc': nowUtc.toIso8601String(),
    };
    _eventBroadcaster
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.varianceResolved,
        payload: payload,
      )
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.varianceResolved,
        payload: payload,
      );

    return variance;
  }

  /// Transitions a `scheduled` or `in_prep` Catering Order to `packed` once
  /// all Pack Items are resolved and all `removed` items are acknowledged.
  Future<CateringOrderDetail> markOrderPacked({
    required ActingStaffAttribution attribution,
    required String orderId,
    required MarkOrderPackedRequest request,
  }) async {
    _authorizePackagingAction(attribution);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final validationError = validateMarkOrderPackedRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final nowUtc = _clock().toUtc();

    final detail = await _pool.runTx((session) async {
      final orderRows = await session.execute(
        Sql.named('''
          SELECT order_number, status
          FROM catering_orders
          WHERE id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (orderRows.isEmpty) {
        throw CateringOrderException.notFound();
      }

      final orderNumber = orderRows.single[0]! as String;
      final currentStatus =
          CateringOrderStatus.fromWireValue(orderRows.single[1]! as String);
      if (currentStatus != CateringOrderStatus.scheduled &&
          currentStatus != CateringOrderStatus.inPrep) {
        throw CateringOrderException.orderNotEditable(
          'Only scheduled or in_prep Catering Orders can be marked packed.',
        );
      }

      final packItems = await _loadPackItems(session, orderId);
      final unresolvedCount = packItems
          .where(
            (item) =>
                item.status == PackItemStatus.pending ||
                item.status == PackItemStatus.needsUpdate,
          )
          .length;
      if (unresolvedCount > 0) {
        throw CateringOrderException.packItemsUnresolved(unresolvedCount);
      }

      final unacknowledgedRemovedCount = packItems
          .where(
            (item) =>
                item.status == PackItemStatus.removed &&
                !item.removedAcknowledged,
          )
          .length;
      if (unacknowledgedRemovedCount > 0) {
        throw CateringOrderException.removedItemsUnacknowledged(
          unacknowledgedRemovedCount,
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = 'packed',
              packed_at = @nowUtc,
              packed_by_staff_id = @actorId,
              packed_station_id = @stationId,
              packed_container_count = @containerCount,
              packed_hot_containers = @hotContainers,
              packed_cold_containers = @coldContainers,
              packed_dry_containers = @dryContainers,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'nowUtc': nowUtc,
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
          'containerCount': request.containerCount,
          'hotContainers': request.hotContainers,
          'coldContainers': request.coldContainers,
          'dryContainers': request.dryContainers,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.orderPacked,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: 'Marked Catering Order $orderNumber Packed '
            '(${request.containerCount} container(s)).',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'previousStatus': currentStatus.wireValue,
          'status': CateringOrderStatus.packed.wireValue,
          'containerCount': request.containerCount,
          if (request.hotContainers != null)
            'hotContainers': request.hotContainers,
          if (request.coldContainers != null)
            'coldContainers': request.coldContainers,
          if (request.dryContainers != null)
            'dryContainers': request.dryContainers,
        },
        createdAtUtc: nowUtc,
      );

      return (await _loadOrderDetail(session, orderId))!;
    });

    final payload = <String, Object?>{
      'orderId': detail.order.id,
      'orderNumber': detail.order.orderNumber,
      'clientName': detail.order.clientName,
      'status': detail.order.status.wireValue,
      'packedContainerCount': request.containerCount,
      if (request.hotContainers != null)
        'packedHotContainers': request.hotContainers,
      if (request.coldContainers != null)
        'packedColdContainers': request.coldContainers,
      if (request.dryContainers != null)
        'packedDryContainers': request.dryContainers,
      'packedByStaffId': attribution.actingStaffMemberId,
      if (attribution.stationId != null)
        'packedStationId': attribution.stationId,
      'packedAtUtc': nowUtc.toIso8601String(),
    };
    _eventBroadcaster
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderPacked,
        payload: payload,
      )
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderPacked,
        payload: payload,
      );

    return detail;
  }

  /// Records a client `Picked Up` Handoff on a `packed` pick-up Catering Order,
  /// transitions the order to `picked_up`, appends an audit event, and
  /// broadcasts `handoff.recorded` on `orders` and `packaging`.
  Future<CateringOrderDetail> recordClientPickup({
    required ActingStaffAttribution attribution,
    required String orderId,
    required RecordClientPickupRequest request,
  }) async {
    _authorizePackagingAction(
      attribution,
      message: 'Only Packager, Manager, or Admin Staff Members may record a '
          'Client Pickup Handoff.',
    );
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final trimmedRecipient = _normalizeOptionalString(request.recipientName);
    final trimmedNote = _normalizeOptionalString(request.note);
    final nowUtc = _clock().toUtc();

    final result = await _pool.runTx((session) async {
      final orderRows = await session.execute(
        Sql.named('''
          SELECT order_number, status, fulfillment_type, packed_container_count
          FROM catering_orders
          WHERE id = @orderId
          FOR UPDATE
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      if (orderRows.isEmpty) {
        throw CateringOrderException.notFound();
      }

      final orderNumber = orderRows.single[0]! as String;
      final currentStatus =
          CateringOrderStatus.fromWireValue(orderRows.single[1]! as String);
      final fulfillmentType =
          FulfillmentType.fromWireValue(orderRows.single[2]! as String);
      final packedContainerCount = (orderRows.single[3] as int?) ?? 1;

      if (fulfillmentType != FulfillmentType.pickup) {
        throw CateringOrderException.conflict(
          'Client Picked Up Handoff is only allowed for pickup Catering '
          'Orders.',
        );
      }
      if (currentStatus != CateringOrderStatus.packed) {
        throw CateringOrderException.conflict(
          'Only packed Catering Orders can be marked Picked Up.',
        );
      }

      final containerCount =
          packedContainerCount >= 1 ? packedContainerCount : 1;

      final insertedHandoff = await session.execute(
        Sql.named('''
          INSERT INTO handoffs (
            catering_order_id,
            trip_id,
            handoff_type,
            expected_container_count,
            actual_container_count,
            recipient_name,
            note,
            staff_member_id,
            station_id,
            occurred_at
          )
          VALUES (
            @orderId,
            NULL,
            @handoffType,
            @containerCount,
            @containerCount,
            @recipientName,
            @note,
            @actorId,
            @stationId,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'handoffType': HandoffType.clientPickup.wireValue,
          'containerCount': containerCount,
          'recipientName': trimmedRecipient,
          'note': trimmedNote,
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
          'nowUtc': nowUtc,
        },
      );
      final handoffId = insertedHandoff.single[0]! as String;

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = @pickedUpStatus,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'pickedUpStatus': CateringOrderStatus.pickedUp.wireValue,
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.handoffRecorded,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: trimmedRecipient != null
            ? 'Recorded Client Pickup Handoff for $orderNumber '
                '(Recipient: $trimmedRecipient).'
            : 'Recorded Client Pickup Handoff for $orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'handoffId': handoffId,
          'handoffType': HandoffType.clientPickup.wireValue,
          'expectedContainerCount': containerCount,
          'actualContainerCount': containerCount,
          if (trimmedRecipient != null) 'recipientName': trimmedRecipient,
          if (trimmedNote != null) 'note': trimmedNote,
        },
        createdAtUtc: nowUtc,
      );

      return (
        detail: (await _loadOrderDetail(session, orderId))!,
        handoffId: handoffId,
        containerCount: containerCount,
      );
    });

    final detail = result.detail;
    final payload = <String, Object?>{
      'handoffId': result.handoffId,
      'orderId': detail.order.id,
      'orderNumber': detail.order.orderNumber,
      'clientName': detail.order.clientName,
      'status': detail.order.status.wireValue,
      'handoffType': HandoffType.clientPickup.wireValue,
      'expectedContainerCount': result.containerCount,
      'actualContainerCount': result.containerCount,
      if (trimmedRecipient != null) 'recipientName': trimmedRecipient,
      if (trimmedNote != null) 'note': trimmedNote,
      'staffMemberId': attribution.actingStaffMemberId,
      if (attribution.stationId != null) 'stationId': attribution.stationId,
      'occurredAtUtc': nowUtc.toIso8601String(),
    };
    _eventBroadcaster
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.handoffRecorded,
        payload: payload,
      )
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.handoffRecorded,
        payload: payload,
      );

    return detail;
  }
}
