import 'dart:convert';

import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/catering/catering_order_exceptions.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_api/src/realtime/event_broadcaster.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

final RegExp _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Manages Catering Order creation, publishing, cancellation, operational
/// queries, and transactional Pack List snapshotting via [PackRuleCalculator].
class CateringOrderService {
  CateringOrderService({
    required Pool<void> pool,
    required EventBroadcaster eventBroadcaster,
    PackRuleCalculator packRuleCalculator = const PackRuleCalculator(),
    PackListDiffer packListDiffer = const PackListDiffer(),
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _packRuleCalculator = packRuleCalculator,
        _packListDiffer = packListDiffer,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final PackRuleCalculator _packRuleCalculator;
  final PackListDiffer _packListDiffer;
  final Clock _clock;

  static const String _orderSummarySelectSql = '''
    SELECT
      o.id,
      o.order_number,
      o.status,
      o.client_name,
      o.client_contact_name,
      o.client_phone,
      o.fulfillment_type,
      o.delivery_address,
      o.handoff_at,
      o.cold_ready_target_at,
      o.hot_ready_target_at,
      o.cold_ready_at,
      o.cold_ready_by_staff_id,
      o.cold_ready_by_station_id,
      o.cold_eta_at,
      o.cold_delay_reason,
      o.hot_ready_at,
      o.hot_ready_by_staff_id,
      o.hot_ready_by_station_id,
      o.hot_eta_at,
      o.hot_delay_reason,
      o.external_invoice_ref,
      o.invoice_pdf_media_id,
      o.dietary_tags,
      o.special_instructions,
      o.cancelled_at,
      o.cancellation_reason,
      o.created_at,
      o.updated_at,
      (
        SELECT COUNT(*)::INT
        FROM catering_order_lines l
        WHERE l.catering_order_id = o.id
      ) AS line_count,
      (
        SELECT COUNT(*)::INT
        FROM pack_items p
        WHERE p.catering_order_id = o.id
      ) AS pack_item_count,
      TO_CHAR(
        (
          o.handoff_at AT TIME ZONE (
            SELECT bistro_timezone
            FROM bistro_settings
            WHERE id = 1
          )
        )::DATE,
        'YYYY-MM-DD'
      ) AS handoff_local_date,
      o.packed_at,
      o.packed_by_staff_id,
      o.packed_station_id,
      o.packed_container_count,
      o.packed_hot_containers,
      o.packed_cold_containers,
      o.packed_dry_containers,
      (
        SELECT COUNT(*)::INT
        FROM variances v
        WHERE v.catering_order_id = o.id
          AND v.status = 'open'
      ) AS open_variance_count
    FROM catering_orders o
  ''';

  /// Lists Catering Orders visible to [principal].
  ///
  /// Managers and Admins may filter by [window], specific [date] (`YYYY-MM-DD`
  /// in bistro local time), and [status]. Cooks, Packagers, and paired
  /// Kitchen/Packaging Stations receive only active operational orders
  /// (`scheduled`, `in_prep`, `packed`), hiding `draft` and `cancelled` orders.
  Future<CateringOrderListResponse> listOrders({
    required RequestPrincipal principal,
    CateringOrderDateWindow? window,
    String? date,
    CateringOrderStatus? status,
  }) async {
    final canViewAllStatuses = _authorizeRead(principal);

    final trimmedDate = _normalizeOptionalString(date);
    if (trimmedDate != null && !_isValidIsoDate(trimmedDate)) {
      throw CateringOrderException.validation(
        'Query parameter "date" must be a valid YYYY-MM-DD date.',
      );
    }

    final nowUtc = _clock().toUtc();
    return _pool.run((session) async {
      final settingsRows = await session.execute(
        Sql.named('''
          SELECT
            bistro_timezone,
            TO_CHAR(
              (@nowUtc::TIMESTAMPTZ AT TIME ZONE bistro_timezone)::DATE,
              'YYYY-MM-DD'
            ),
            default_cold_lead_minutes,
            default_hot_lead_minutes
          FROM bistro_settings
          WHERE id = 1
        '''),
        parameters: <String, Object?>{'nowUtc': nowUtc},
      );
      final settingsRow = settingsRows.single;
      final bistroTimezone = settingsRow[0]! as String;
      final bistroLocalDate = settingsRow[1]! as String;
      final defaultColdLeadMinutes = settingsRow[2]! as int;
      final defaultHotLeadMinutes = settingsRow[3]! as int;

      final whereClauses = <String>[];
      final params = <String, Object?>{};

      if (!canViewAllStatuses) {
        whereClauses.add("o.status IN ('scheduled', 'in_prep', 'packed')");
        if (status != null) {
          if (!status.isOperationalActive) {
            return CateringOrderListResponse(
              bistroTimezone: bistroTimezone,
              bistroLocalDate: bistroLocalDate,
              defaultColdLeadMinutes: defaultColdLeadMinutes,
              defaultHotLeadMinutes: defaultHotLeadMinutes,
              orders: const <CateringOrderSummary>[],
            );
          }
          whereClauses.add('o.status = @status');
          params['status'] = status.wireValue;
        }
      } else if (status != null) {
        whereClauses.add('o.status = @status');
        params['status'] = status.wireValue;
      }

      if (trimmedDate != null) {
        whereClauses.add(
          '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE = '
          '@filterDate::DATE',
        );
        params['bistroTimezone'] = bistroTimezone;
        params['filterDate'] = trimmedDate;
      } else if (window != null && window != CateringOrderDateWindow.all) {
        final comparator = switch (window) {
          CateringOrderDateWindow.today => '=',
          CateringOrderDateWindow.tomorrowPlus => '>',
          CateringOrderDateWindow.allUpcoming => '>=',
          CateringOrderDateWindow.all => '',
        };
        whereClauses.add(
          '(o.handoff_at AT TIME ZONE @bistroTimezone)::DATE $comparator '
          '@todayLocalDate::DATE',
        );
        params['bistroTimezone'] = bistroTimezone;
        params['todayLocalDate'] = bistroLocalDate;
      }

      final whereSql =
          whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

      final rows = await session.execute(
        Sql.named('''
          $_orderSummarySelectSql
          $whereSql
          ORDER BY o.handoff_at ASC, o.created_at ASC, o.id ASC
        '''),
        parameters: params,
      );

      final orders = rows.map(_mapOrderSummary).toList(growable: false);
      return CateringOrderListResponse(
        bistroTimezone: bistroTimezone,
        bistroLocalDate: bistroLocalDate,
        defaultColdLeadMinutes: defaultColdLeadMinutes,
        defaultHotLeadMinutes: defaultHotLeadMinutes,
        orders: orders,
      );
    });
  }

  /// Fetches a single Catering Order with its lines and generated Pack List.
  Future<CateringOrderDetail> getOrder({
    required RequestPrincipal principal,
    required String orderId,
  }) async {
    final canViewAllStatuses = _authorizeRead(principal);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    return _pool.run((session) async {
      final detail = await _loadOrderDetail(session, orderId);
      if (detail == null) {
        throw CateringOrderException.notFound();
      }
      if (!canViewAllStatuses && !detail.order.status.isOperationalActive) {
        throw CateringOrderException.notFound();
      }
      return detail;
    });
  }

  /// Creates a Catering Order (`draft` or `scheduled`). When created as
  /// `scheduled`, snapshots and persists its initial Pack List via
  /// [PackRuleCalculator] in the same transaction and broadcasts
  /// `order.created` on `orders` and `packaging`.
  Future<CateringOrderDetail> createOrder({
    required String actorStaffMemberId,
    required CreateCateringOrderRequest request,
  }) async {
    final validationError = validateCreateCateringOrderRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    for (var i = 0; i < request.lines.length; i++) {
      if (!_uuidPattern.hasMatch(request.lines[i].menuItemId)) {
        throw CateringOrderException.notFound(
          'Menu Item for order line #${i + 1} was not found.',
        );
      }
    }

    final normalizedPdfId = _normalizeOptionalString(request.invoicePdfMediaId);
    if (normalizedPdfId != null && !_uuidPattern.hasMatch(normalizedPdfId)) {
      throw CateringOrderException.notFound(
        'Invoice PDF media object not found.',
      );
    }

    final nowUtc = _clock().toUtc();
    final trimmedClientName = request.clientName.trim();
    final trimmedContactName =
        _normalizeOptionalString(request.clientContactName);
    final trimmedPhone = _normalizeOptionalString(request.clientPhone);
    final trimmedAddress = request.fulfillmentType == FulfillmentType.delivery
        ? request.deliveryAddress!.trim()
        : _normalizeOptionalString(request.deliveryAddress);
    final trimmedInvoiceRef =
        _normalizeOptionalString(request.externalInvoiceRef);
    final trimmedInstructions =
        _normalizeOptionalString(request.specialInstructions);
    final normalizedOrderTags = _normalizeTagList(request.dietaryTags);

    final detail = await _pool.runTx((session) async {
      final settingsRows = await session.execute(
        'SELECT default_cold_lead_minutes, default_hot_lead_minutes '
        'FROM bistro_settings WHERE id = 1',
      );
      final defaultColdLeadMinutes = settingsRows.single[0]! as int;
      final defaultHotLeadMinutes = settingsRows.single[1]! as int;

      if (normalizedPdfId != null) {
        await _validateInvoicePdfMedia(session, normalizedPdfId);
      }

      final uniqueMenuItemIds = request.lines
          .map((line) => line.menuItemId)
          .toSet()
          .toList(growable: false);
      final menuItemsById = await _loadMenuItemsWithRules(
        session,
        uniqueMenuItemIds,
      );

      for (final line in request.lines) {
        final menuItem = menuItemsById[line.menuItemId];
        if (menuItem == null) {
          throw CateringOrderException.notFound('Menu Item not found.');
        }
        if (!menuItem.isActive) {
          throw CateringOrderException.menuItemInactive(menuItem.name);
        }
      }

      final defaultTargets = computeDefaultReadyTargets(
        handoffAtUtc: request.handoffAtUtc,
        bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
        bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
        lineLeadTimes: request.lines.map((line) {
          final item = menuItemsById[line.menuItemId]!;
          return (
            defaultColdLeadMinutes: item.defaultColdLeadMinutes,
            defaultHotLeadMinutes: item.defaultHotLeadMinutes,
          );
        }),
      );

      final coldReadyTargetAtUtc = request.coldReadyTargetAtUtc?.toUtc() ??
          defaultTargets.coldReadyTargetAtUtc;
      final hotReadyTargetAtUtc = request.hotReadyTargetAtUtc?.toUtc() ??
          defaultTargets.hotReadyTargetAtUtc;

      final insertedOrder = await session.execute(
        Sql.named('''
          INSERT INTO catering_orders (
            status,
            client_name,
            client_contact_name,
            client_phone,
            fulfillment_type,
            delivery_address,
            handoff_at,
            cold_ready_target_at,
            hot_ready_target_at,
            external_invoice_ref,
            invoice_pdf_media_id,
            dietary_tags,
            special_instructions,
            created_by_staff_id,
            updated_by_staff_id,
            created_at,
            updated_at
          )
          VALUES (
            @status,
            @clientName,
            @clientContactName,
            @clientPhone,
            @fulfillmentType,
            @deliveryAddress,
            @handoffAt,
            @coldReadyTargetAt,
            @hotReadyTargetAt,
            @externalInvoiceRef,
            @invoicePdfMediaId,
            @dietaryTags,
            @specialInstructions,
            @actorId,
            @actorId,
            @nowUtc,
            @nowUtc
          )
          RETURNING id, order_number
        '''),
        parameters: <String, Object?>{
          'status': request.status.wireValue,
          'clientName': trimmedClientName,
          'clientContactName': trimmedContactName,
          'clientPhone': trimmedPhone,
          'fulfillmentType': request.fulfillmentType.wireValue,
          'deliveryAddress': trimmedAddress,
          'handoffAt': request.handoffAtUtc.toUtc(),
          'coldReadyTargetAt': coldReadyTargetAtUtc,
          'hotReadyTargetAt': hotReadyTargetAtUtc,
          'externalInvoiceRef': trimmedInvoiceRef,
          'invoicePdfMediaId': TypedValue<String>(Type.uuid, normalizedPdfId),
          'dietaryTags': TypedValue(Type.textArray, normalizedOrderTags),
          'specialInstructions': trimmedInstructions,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      final orderId = insertedOrder.single[0]! as String;
      final orderNumber = insertedOrder.single[1]! as String;

      final calcLines = <PackCalculationLine>[];
      for (var i = 0; i < request.lines.length; i++) {
        final line = request.lines[i];
        final menuItem = menuItemsById[line.menuItemId]!;
        final lineTags = _normalizeTagList(line.dietaryTags);
        final lineInstructions =
            _normalizeOptionalString(line.specialInstructions);

        await session.execute(
          Sql.named('''
            INSERT INTO catering_order_lines (
              catering_order_id,
              sort_order,
              menu_item_id,
              menu_item_name_snapshot,
              quantity,
              dietary_tags,
              special_instructions,
              created_at,
              updated_at
            )
            VALUES (
              @orderId,
              @sortOrder,
              @menuItemId,
              @menuItemNameSnapshot,
              @quantity,
              @dietaryTags,
              @specialInstructions,
              @nowUtc,
              @nowUtc
            )
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, orderId),
            'sortOrder': i,
            'menuItemId': TypedValue(Type.uuid, menuItem.id),
            'menuItemNameSnapshot': menuItem.name,
            'quantity': line.quantity,
            'dietaryTags': TypedValue(Type.textArray, lineTags),
            'specialInstructions': lineInstructions,
            'nowUtc': nowUtc,
          },
        );

        calcLines.add(
          PackCalculationLine(
            orderLineQuantity: line.quantity,
            packRules: menuItem.packRules
                .map((rule) => rule.toInput())
                .toList(growable: false),
            dietaryTags: lineTags,
            lineSpecialInstructions: lineInstructions,
          ),
        );
      }

      var packItemCount = 0;
      if (request.status == CateringOrderStatus.scheduled) {
        final calculatedItems = _packRuleCalculator.calculate(calcLines);
        packItemCount = calculatedItems.length;
        await _insertPackItems(
          session,
          orderId: orderId,
          items: calculatedItems,
          nowUtc: nowUtc,
        );
      }

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.orderCreated,
        actorStaffMemberId: actorStaffMemberId,
        summary: 'Created Catering Order $orderNumber '
            '(${request.status.wireValue}).',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'status': request.status.wireValue,
          'lineCount': request.lines.length,
          'packItemCount': packItemCount,
        },
        createdAtUtc: nowUtc,
      );

      return (await _loadOrderDetail(session, orderId))!;
    });

    if (detail.order.status == CateringOrderStatus.scheduled) {
      _broadcastOrderCreated(detail);
    }

    return detail;
  }

  /// Publishes a `draft` Catering Order to `scheduled`, generating and
  /// persisting its initial Pack List in the same transaction and broadcasting
  /// `order.created` on `orders` and `packaging`.
  Future<CateringOrderDetail> publishOrder({
    required String actorStaffMemberId,
    required String orderId,
  }) async {
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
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
      if (currentStatus == CateringOrderStatus.cancelled) {
        throw CateringOrderException.orderAlreadyCancelled();
      }
      if (currentStatus != CateringOrderStatus.draft) {
        throw CateringOrderException.conflict(
          'Only draft Catering Orders can be published.',
        );
      }

      final lineRows = await session.execute(
        Sql.named('''
          SELECT menu_item_id, quantity, dietary_tags, special_instructions
          FROM catering_order_lines
          WHERE catering_order_id = @orderId
          ORDER BY sort_order ASC, id ASC
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );

      final uniqueMenuItemIds = lineRows
          .map((row) => row[0]! as String)
          .toSet()
          .toList(growable: false);
      final menuItemsById = await _loadMenuItemsWithRules(
        session,
        uniqueMenuItemIds,
      );

      final calcLines = <PackCalculationLine>[];
      for (final row in lineRows) {
        final menuItemId = row[0]! as String;
        final menuItem = menuItemsById[menuItemId];
        if (menuItem == null) {
          throw CateringOrderException.notFound('Menu Item not found.');
        }
        if (!menuItem.isActive) {
          throw CateringOrderException.menuItemInactive(menuItem.name);
        }
        calcLines.add(
          PackCalculationLine(
            orderLineQuantity: row[1]! as int,
            packRules: menuItem.packRules
                .map((rule) => rule.toInput())
                .toList(growable: false),
            dietaryTags: _readTextArray(row[2]),
            lineSpecialInstructions: row[3] as String?,
          ),
        );
      }

      final calculatedItems = _packRuleCalculator.calculate(calcLines);
      await _insertPackItems(
        session,
        orderId: orderId,
        items: calculatedItems,
        nowUtc: nowUtc,
      );

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = 'scheduled',
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.orderCreated,
        actorStaffMemberId: actorStaffMemberId,
        summary: 'Published draft Catering Order $orderNumber to scheduled.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'status': CateringOrderStatus.scheduled.wireValue,
          'packItemCount': calculatedItems.length,
        },
        createdAtUtc: nowUtc,
      );

      return (await _loadOrderDetail(session, orderId))!;
    });

    _broadcastOrderCreated(detail);
    return detail;
  }

  /// Cancels an uncompleted Catering Order with a required non-empty reason,
  /// records an audit event, and broadcasts `order.cancelled` on `orders`,
  /// `packaging`, and `alerts`.
  Future<CateringOrderDetail> cancelOrder({
    required String actorStaffMemberId,
    required String orderId,
    required CancelCateringOrderRequest request,
  }) async {
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final trimmedReason = request.reason.trim();
    if (trimmedReason.isEmpty) {
      throw CateringOrderException.validation(
        'Cancellation reason is required.',
      );
    }

    final nowUtc = _clock().toUtc();
    final result = await _pool.runTx((session) async {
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
      if (currentStatus == CateringOrderStatus.cancelled) {
        throw CateringOrderException.orderAlreadyCancelled();
      }
      if (!currentStatus.isCancellable) {
        throw CateringOrderException.orderNotEditable(
          'Catering Order in status "${currentStatus.wireValue}" cannot be '
          'cancelled.',
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = 'cancelled',
              cancelled_at = @nowUtc,
              cancelled_by_staff_id = @actorId,
              cancellation_reason = @reason,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'reason': trimmedReason,
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.orderCancelled,
        actorStaffMemberId: actorStaffMemberId,
        summary: 'Cancelled Catering Order $orderNumber: $trimmedReason',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'previousStatus': currentStatus.wireValue,
          'reason': trimmedReason,
        },
        createdAtUtc: nowUtc,
      );

      return (
        detail: (await _loadOrderDetail(session, orderId))!,
        wasDraft: currentStatus == CateringOrderStatus.draft,
      );
    });

    final detail = result.detail;
    if (!result.wasDraft) {
      final payload = <String, Object?>{
        'orderId': detail.order.id,
        'orderNumber': detail.order.orderNumber,
        'status': detail.order.status.wireValue,
        'clientName': detail.order.clientName,
        'reason': trimmedReason,
        'cancelledAtUtc':
            detail.order.cancelledAtUtc!.toUtc().toIso8601String(),
      };
      _eventBroadcaster
        ..publish(
          topic: EventTopic.orders,
          eventType: RealtimeEventTypes.orderCancelled,
          payload: payload,
        )
        ..publish(
          topic: EventTopic.packaging,
          eventType: RealtimeEventTypes.orderCancelled,
          payload: payload,
        )
        ..publish(
          topic: EventTopic.alerts,
          eventType: RealtimeEventTypes.orderCancelled,
          payload: payload,
        );
    }

    return detail;
  }

  /// Updates an editable Catering Order (`draft`, `scheduled`, `in_prep`, or
  /// `packed` with `confirmReopenPacked: true`), diffs its recomputed Pack
  /// List transactionally via [PackListDiffer], records an audit event, and
  /// broadcasts `order.mid_flight_edited` + `alert.order_mid_flight_edited`
  /// whenever an active Pack List changes (or a `packed` order is reopened).
  Future<CateringOrderDetail> updateOrder({
    required String actorStaffMemberId,
    required String orderId,
    required UpdateCateringOrderRequest request,
  }) async {
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final validationError = validateUpdateCateringOrderRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    for (var i = 0; i < request.lines.length; i++) {
      if (!_uuidPattern.hasMatch(request.lines[i].menuItemId)) {
        throw CateringOrderException.notFound(
          'Menu Item for order line #${i + 1} was not found.',
        );
      }
    }

    final normalizedPdfId = _normalizeOptionalString(request.invoicePdfMediaId);
    if (normalizedPdfId != null && !_uuidPattern.hasMatch(normalizedPdfId)) {
      throw CateringOrderException.notFound(
        'Invoice PDF media object not found.',
      );
    }

    final nowUtc = _clock().toUtc();
    final trimmedClientName = request.clientName.trim();
    final trimmedContactName =
        _normalizeOptionalString(request.clientContactName);
    final trimmedPhone = _normalizeOptionalString(request.clientPhone);
    final trimmedAddress = request.fulfillmentType == FulfillmentType.delivery
        ? request.deliveryAddress!.trim()
        : _normalizeOptionalString(request.deliveryAddress);
    final trimmedInvoiceRef =
        _normalizeOptionalString(request.externalInvoiceRef);
    final trimmedInstructions =
        _normalizeOptionalString(request.specialInstructions);
    final normalizedOrderTags = _normalizeTagList(request.dietaryTags);

    final result = await _pool.runTx((session) async {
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

      if (currentStatus == CateringOrderStatus.cancelled) {
        throw CateringOrderException.orderNotEditable(
          'Cancelled Catering Orders cannot be edited.',
        );
      }
      if (!currentStatus.isEditable) {
        throw CateringOrderException.orderNotEditable(
          'Catering Order in status "${currentStatus.wireValue}" cannot be '
          'edited.',
        );
      }

      final reopenedFromPacked = currentStatus == CateringOrderStatus.packed;
      if (reopenedFromPacked && !request.confirmReopenPacked) {
        throw CateringOrderException.orderReopenConfirmationRequired();
      }

      final settingsRows = await session.execute(
        'SELECT default_cold_lead_minutes, default_hot_lead_minutes '
        'FROM bistro_settings WHERE id = 1',
      );
      final defaultColdLeadMinutes = settingsRows.single[0]! as int;
      final defaultHotLeadMinutes = settingsRows.single[1]! as int;

      if (normalizedPdfId != null) {
        await _validateInvoicePdfMedia(session, normalizedPdfId);
      }

      final existingLineMenuRows = await session.execute(
        Sql.named('''
          SELECT DISTINCT menu_item_id
          FROM catering_order_lines
          WHERE catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      final existingMenuItemIds =
          existingLineMenuRows.map((row) => row[0]! as String).toSet();

      final uniqueMenuItemIds = request.lines
          .map((line) => line.menuItemId)
          .toSet()
          .toList(growable: false);
      final menuItemsById = await _loadMenuItemsWithRules(
        session,
        uniqueMenuItemIds,
      );

      for (final line in request.lines) {
        final menuItem = menuItemsById[line.menuItemId];
        if (menuItem == null) {
          throw CateringOrderException.notFound('Menu Item not found.');
        }
        if (!menuItem.isActive && !existingMenuItemIds.contains(menuItem.id)) {
          throw CateringOrderException.menuItemInactive(menuItem.name);
        }
      }

      final defaultTargets = computeDefaultReadyTargets(
        handoffAtUtc: request.handoffAtUtc,
        bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
        bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
        lineLeadTimes: request.lines.map((line) {
          final item = menuItemsById[line.menuItemId]!;
          return (
            defaultColdLeadMinutes: item.defaultColdLeadMinutes,
            defaultHotLeadMinutes: item.defaultHotLeadMinutes,
          );
        }),
      );

      final coldReadyTargetAtUtc = request.coldReadyTargetAtUtc?.toUtc() ??
          defaultTargets.coldReadyTargetAtUtc;
      final hotReadyTargetAtUtc = request.hotReadyTargetAtUtc?.toUtc() ??
          defaultTargets.hotReadyTargetAtUtc;
      final nextStatus =
          reopenedFromPacked ? CateringOrderStatus.inPrep : currentStatus;

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET status = @status,
              client_name = @clientName,
              client_contact_name = @clientContactName,
              client_phone = @clientPhone,
              fulfillment_type = @fulfillmentType,
              delivery_address = @deliveryAddress,
              handoff_at = @handoffAt,
              cold_ready_target_at = @coldReadyTargetAt,
              hot_ready_target_at = @hotReadyTargetAt,
              external_invoice_ref = @externalInvoiceRef,
              invoice_pdf_media_id = @invoicePdfMediaId,
              dietary_tags = @dietaryTags,
              special_instructions = @specialInstructions,
              packed_at = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_at END,
              packed_by_staff_id = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_by_staff_id END,
              packed_station_id = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_station_id END,
              packed_container_count = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_container_count END,
              packed_hot_containers = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_hot_containers END,
              packed_cold_containers = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_cold_containers END,
              packed_dry_containers = CASE WHEN @reopenedFromPacked THEN NULL ELSE packed_dry_containers END,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'status': nextStatus.wireValue,
          'clientName': trimmedClientName,
          'clientContactName': trimmedContactName,
          'clientPhone': trimmedPhone,
          'fulfillmentType': request.fulfillmentType.wireValue,
          'deliveryAddress': trimmedAddress,
          'handoffAt': request.handoffAtUtc.toUtc(),
          'coldReadyTargetAt': coldReadyTargetAtUtc,
          'hotReadyTargetAt': hotReadyTargetAtUtc,
          'externalInvoiceRef': trimmedInvoiceRef,
          'invoicePdfMediaId': TypedValue<String>(Type.uuid, normalizedPdfId),
          'dietaryTags': TypedValue(Type.textArray, normalizedOrderTags),
          'specialInstructions': trimmedInstructions,
          'reopenedFromPacked': reopenedFromPacked,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          DELETE FROM catering_order_lines
          WHERE catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );

      final calcLines = <PackCalculationLine>[];
      for (var i = 0; i < request.lines.length; i++) {
        final line = request.lines[i];
        final menuItem = menuItemsById[line.menuItemId]!;
        final lineTags = _normalizeTagList(line.dietaryTags);
        final lineInstructions =
            _normalizeOptionalString(line.specialInstructions);

        await session.execute(
          Sql.named('''
            INSERT INTO catering_order_lines (
              catering_order_id,
              sort_order,
              menu_item_id,
              menu_item_name_snapshot,
              quantity,
              dietary_tags,
              special_instructions,
              created_at,
              updated_at
            )
            VALUES (
              @orderId,
              @sortOrder,
              @menuItemId,
              @menuItemNameSnapshot,
              @quantity,
              @dietaryTags,
              @specialInstructions,
              @nowUtc,
              @nowUtc
            )
          '''),
          parameters: <String, Object?>{
            'orderId': TypedValue(Type.uuid, orderId),
            'sortOrder': i,
            'menuItemId': TypedValue(Type.uuid, menuItem.id),
            'menuItemNameSnapshot': menuItem.name,
            'quantity': line.quantity,
            'dietaryTags': TypedValue(Type.textArray, lineTags),
            'specialInstructions': lineInstructions,
            'nowUtc': nowUtc,
          },
        );

        calcLines.add(
          PackCalculationLine(
            orderLineQuantity: line.quantity,
            packRules: menuItem.packRules
                .map((rule) => rule.toInput())
                .toList(growable: false),
            dietaryTags: lineTags,
            lineSpecialInstructions: lineInstructions,
          ),
        );
      }

      PackListDiffResult? diff;
      if (currentStatus != CateringOrderStatus.draft) {
        final existingPackItems = await _loadPackItems(session, orderId);
        final calculatedItems = _packRuleCalculator.calculate(calcLines);
        diff = _packListDiffer.diff(
          existingItems: existingPackItems,
          calculatedItems: calculatedItems,
          orderStatus: currentStatus,
        );
        await _applyPackListDiff(
          session,
          orderId: orderId,
          diff: diff,
          actorStaffMemberId: actorStaffMemberId,
          nowUtc: nowUtc,
        );
      }

      final diffHasChanges = diff?.hasChanges ?? false;
      final isMidFlightBroadcast = currentStatus != CateringOrderStatus.draft &&
          (diffHasChanges || reopenedFromPacked);
      final eventType = isMidFlightBroadcast
          ? RealtimeEventTypes.orderMidFlightEdited
          : RealtimeEventTypes.orderUpdated;

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: eventType,
        actorStaffMemberId: actorStaffMemberId,
        summary: reopenedFromPacked
            ? 'Reopened packed Catering Order $orderNumber to in_prep and '
                'applied mid-flight edits.'
            : isMidFlightBroadcast
                ? 'Applied mid-flight edit to Catering Order $orderNumber.'
                : 'Updated Catering Order $orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'previousStatus': currentStatus.wireValue,
          'status': nextStatus.wireValue,
          'reopenedFromPacked': reopenedFromPacked,
          'changedCount': diff?.changedCount ?? 0,
          'addedCount': diff?.addedCount ?? 0,
          'removedCount': diff?.removedCount ?? 0,
        },
        createdAtUtc: nowUtc,
      );

      return (
        detail: (await _loadOrderDetail(session, orderId))!,
        wasDraft: currentStatus == CateringOrderStatus.draft,
        isMidFlightBroadcast: isMidFlightBroadcast,
        reopenedFromPacked: reopenedFromPacked,
        changedCount: diff?.changedCount ?? 0,
        addedCount: diff?.addedCount ?? 0,
        removedCount: diff?.removedCount ?? 0,
      );
    });

    final detail = result.detail;
    if (!result.wasDraft) {
      if (result.isMidFlightBroadcast) {
        final payload = <String, Object?>{
          'orderId': detail.order.id,
          'orderNumber': detail.order.orderNumber,
          'status': detail.order.status.wireValue,
          'clientName': detail.order.clientName,
          'reopenedFromPacked': result.reopenedFromPacked,
          'changedCount': result.changedCount,
          'addedCount': result.addedCount,
          'removedCount': result.removedCount,
          'updatedAtUtc': detail.order.updatedAtUtc.toUtc().toIso8601String(),
        };
        _eventBroadcaster
          ..publish(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderMidFlightEdited,
            payload: payload,
          )
          ..publish(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderMidFlightEdited,
            payload: payload,
          )
          ..publish(
            topic: EventTopic.alerts,
            eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
            payload: payload,
          );
      } else {
        final payload = <String, Object?>{
          'orderId': detail.order.id,
          'orderNumber': detail.order.orderNumber,
          'status': detail.order.status.wireValue,
          'clientName': detail.order.clientName,
          'updatedAtUtc': detail.order.updatedAtUtc.toUtc().toIso8601String(),
        };
        _eventBroadcaster
          ..publish(
            topic: EventTopic.orders,
            eventType: RealtimeEventTypes.orderUpdated,
            payload: payload,
          )
          ..publish(
            topic: EventTopic.packaging,
            eventType: RealtimeEventTypes.orderUpdated,
            payload: payload,
          );
      }
    }

    return detail;
  }

  /// Adds an ad-hoc Pack Item to an active Catering Order's Pack List.
  /// Allowed for individual Manager/Admin/Packager sessions and paired
  /// Stations with a verified Packager/Manager/Admin acting PIN.
  Future<CateringOrderDetail> addAdHocPackItem({
    required ActingStaffAttribution attribution,
    required String orderId,
    required CreateAdHocPackItemRequest request,
  }) async {
    _authorizePackagingAction(attribution);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final validationError = validateCreateAdHocPackItemRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }

    final nowUtc = _clock().toUtc();
    final componentName = request.componentName.trim();
    final unitLabel = request.unitLabel.trim();
    final labelTemplate = _normalizeOptionalString(request.labelTemplate);
    final packNotes = _normalizeOptionalString(request.packNotes);
    final dietaryTags = _normalizeTagList(request.dietaryTags);

    final result = await _pool.runTx((session) async {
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
          'Ad-hoc Pack Items can only be added to scheduled or in_prep '
          'Catering Orders.',
        );
      }

      final maxSortRows = await session.execute(
        Sql.named('''
          SELECT COALESCE(MAX(sort_order), -1)::INT
          FROM pack_items
          WHERE catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );
      final nextSortOrder = (maxSortRows.single[0]! as int) + 1;

      final insertedRows = await session.execute(
        Sql.named('''
          INSERT INTO pack_items (
            catering_order_id,
            sort_order,
            source_key,
            component_name,
            zone,
            prep_horizon,
            quantity,
            unit_label,
            label_template,
            pack_notes,
            dietary_tags,
            status,
            is_ad_hoc,
            is_mid_flight_addition,
            created_by_staff_id,
            created_by_station_id,
            created_at,
            updated_at
          )
          VALUES (
            @orderId,
            @sortOrder,
            NULL,
            @componentName,
            @zone,
            @prepHorizon,
            @quantity,
            @unitLabel,
            @labelTemplate,
            @packNotes,
            @dietaryTags,
            'pending',
            TRUE,
            FALSE,
            @actorId,
            @stationId,
            @nowUtc,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'sortOrder': nextSortOrder,
          'componentName': componentName,
          'zone': request.zone.wireValue,
          'prepHorizon': request.prepHorizon.wireValue,
          'quantity': request.quantity,
          'unitLabel': unitLabel,
          'labelTemplate': labelTemplate,
          'packNotes': packNotes,
          'dietaryTags': TypedValue(Type.textArray, dietaryTags),
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
          'nowUtc': nowUtc,
        },
      );
      final packItemId = insertedRows.single[0]! as String;

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.packItemAdded,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: 'Added ad-hoc Pack Item "$componentName" to $orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'packItemId': packItemId,
          'componentName': componentName,
          'quantity': request.quantity,
          'unitLabel': unitLabel,
          'zone': request.zone.wireValue,
          'prepHorizon': request.prepHorizon.wireValue,
        },
        createdAtUtc: nowUtc,
      );

      return (
        detail: (await _loadOrderDetail(session, orderId))!,
        packItemId: packItemId,
      );
    });

    final detail = result.detail;
    _eventBroadcaster.publish(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.packItemAdded,
      payload: <String, Object?>{
        'orderId': detail.order.id,
        'orderNumber': detail.order.orderNumber,
        'packItemId': result.packItemId,
        'componentName': componentName,
        'quantity': request.quantity,
        'unitLabel': unitLabel,
        'zone': request.zone.wireValue,
        'prepHorizon': request.prepHorizon.wireValue,
        'isAdHoc': true,
      },
    );

    return detail;
  }

  /// Removes an unstarted (`pending`) ad-hoc Pack Item from an active Catering
  /// Order's Pack List.
  Future<CateringOrderDetail> removeAdHocPackItem({
    required ActingStaffAttribution attribution,
    required String orderId,
    required String packItemId,
  }) async {
    _authorizePackagingAction(attribution);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }
    if (!_uuidPattern.hasMatch(packItemId)) {
      throw CateringOrderException.notFound('Pack Item not found.');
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
          'Ad-hoc Pack Items can only be removed from scheduled or in_prep '
          'Catering Orders.',
        );
      }

      final itemRows = await session.execute(
        Sql.named('''
          SELECT component_name, status, is_ad_hoc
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
      final itemStatus =
          PackItemStatus.fromWireValue(itemRows.single[1]! as String);
      final isAdHoc = itemRows.single[2]! as bool;

      if (!isAdHoc) {
        throw CateringOrderException.conflict(
          'Only ad-hoc Pack Items can be deleted directly.',
        );
      }
      if (itemStatus != PackItemStatus.pending) {
        throw CateringOrderException.conflict(
          'Only unstarted (pending) ad-hoc Pack Items can be removed.',
        );
      }

      await session.execute(
        Sql.named('''
          DELETE FROM pack_items
          WHERE id = @packItemId AND catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'packItemId': TypedValue(Type.uuid, packItemId),
          'orderId': TypedValue(Type.uuid, orderId),
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.packItemUpdated,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: 'Removed unstarted ad-hoc Pack Item "$componentName" from '
            '$orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'packItemId': packItemId,
          'componentName': componentName,
          'deletedAdHoc': true,
        },
        createdAtUtc: nowUtc,
      );

      return (await _loadOrderDetail(session, orderId))!;
    });

    _eventBroadcaster.publish(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.packItemUpdated,
      payload: <String, Object?>{
        'orderId': detail.order.id,
        'orderNumber': detail.order.orderNumber,
        'packItemId': packItemId,
        'deletedAdHoc': true,
      },
    );

    return detail;
  }

  /// Acknowledges a `removed` Pack Item on an active Catering Order's Pack
  /// List, recording acting Staff Member, optional Station, and timestamp, and
  /// broadcasting `pack_item.removal_acknowledged` on `packaging`.
  Future<CateringOrderDetail> acknowledgeRemovedPackItem({
    required ActingStaffAttribution attribution,
    required String orderId,
    required String packItemId,
  }) async {
    _authorizePackagingAction(attribution);
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }
    if (!_uuidPattern.hasMatch(packItemId)) {
      throw CateringOrderException.notFound('Pack Item not found.');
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
      if (!currentStatus.isOperationalActive) {
        throw CateringOrderException.orderNotEditable(
          'Removed Pack Items can only be acknowledged on active Catering '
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
      final itemStatus =
          PackItemStatus.fromWireValue(itemRows.single[1]! as String);
      if (itemStatus != PackItemStatus.removed) {
        throw CateringOrderException.conflict(
          'Only Pack Items in "removed" status can be acknowledged.',
        );
      }

      await session.execute(
        Sql.named('''
          UPDATE pack_items
          SET removed_acknowledged = TRUE,
              removed_acknowledged_at = @nowUtc,
              removed_acknowledged_by_staff_id = @actorId,
              removed_acknowledged_by_station_id = @stationId,
              updated_by_staff_id = @actorId,
              updated_by_station_id = @stationId,
              updated_at = @nowUtc
          WHERE id = @packItemId AND catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'packItemId': TypedValue(Type.uuid, packItemId),
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
          'nowUtc': nowUtc,
        },
      );

      await session.execute(
        Sql.named('''
          UPDATE catering_orders
          SET updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @orderId
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
          'nowUtc': nowUtc,
        },
      );

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.packItemRemovalAcknowledged,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: 'Acknowledged removal of Pack Item "$componentName" on '
            '$orderNumber.',
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'packItemId': packItemId,
          'componentName': componentName,
        },
        createdAtUtc: nowUtc,
      );

      return (await _loadOrderDetail(session, orderId))!;
    });

    _eventBroadcaster.publish(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.packItemRemovalAcknowledged,
      payload: <String, Object?>{
        'orderId': detail.order.id,
        'orderNumber': detail.order.orderNumber,
        'packItemId': packItemId,
        'acknowledgedByStaffId': attribution.actingStaffMemberId,
        if (attribution.stationId != null)
          'acknowledgedByStationId': attribution.stationId,
        'acknowledgedAtUtc': nowUtc.toIso8601String(),
      },
    );

    return detail;
  }

  /// Updates Kitchen Cold or Hot readiness (`mark_ready`, `undo_ready`, or
  /// `delay_eta`) on a `scheduled` or `in_prep` Catering Order.
  ///
  /// Automatically transitions `scheduled` orders to `in_prep`, appends an
  /// entry to `catering_order_events`, and broadcasts
  /// `order.kitchen_readiness_updated` on `orders` and `packaging` (plus
  /// `alert.kitchen_delay_eta` on `alerts` when a delay is logged).
  Future<CateringOrderDetail> updateKitchenReadiness({
    required ActingStaffAttribution attribution,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
  }) async {
    _authorizeKitchenAction(attribution);
    final validationError = validateUpdateKitchenReadinessRequest(request);
    if (validationError != null) {
      throw CateringOrderException.validation(
        validationError.message,
        code: validationError.code,
      );
    }
    if (!_uuidPattern.hasMatch(orderId)) {
      throw CateringOrderException.notFound();
    }

    final nowUtc = _clock().toUtc();
    final normalizedReason = _normalizeOptionalString(request.delayReason);
    final etaAtUtc = request.etaAtUtc?.toUtc();

    final result = await _pool.runTx((session) async {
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
          'Kitchen readiness can only be updated on scheduled or in_prep '
          'Catering Orders.',
        );
      }

      final shouldTransitionToInPrep =
          currentStatus == CateringOrderStatus.scheduled &&
              (request.action == KitchenReadinessAction.markReady ||
                  request.action == KitchenReadinessAction.delayEta);
      final nextStatus =
          shouldTransitionToInPrep ? CateringOrderStatus.inPrep : currentStatus;

      final zonePrefix =
          request.zone == KitchenReadinessZone.cold ? 'cold' : 'hot';
      final zoneLabel = request.zone.displayName;

      switch (request.action) {
        case KitchenReadinessAction.markReady:
          await session.execute(
            Sql.named('''
              UPDATE catering_orders
              SET status = @nextStatus,
                  ${zonePrefix}_ready_at = @nowUtc,
                  ${zonePrefix}_ready_by_staff_id = @actorId,
                  ${zonePrefix}_ready_by_station_id = @stationId,
                  ${zonePrefix}_eta_at = NULL,
                  ${zonePrefix}_delay_reason = NULL,
                  updated_by_staff_id = @actorId,
                  updated_at = @nowUtc
              WHERE id = @orderId
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'nextStatus': nextStatus.wireValue,
              'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
              'stationId': TypedValue<String>(Type.uuid, attribution.stationId),
              'nowUtc': nowUtc,
            },
          );
        case KitchenReadinessAction.undoReady:
          await session.execute(
            Sql.named('''
              UPDATE catering_orders
              SET status = @nextStatus,
                  ${zonePrefix}_ready_at = NULL,
                  ${zonePrefix}_ready_by_staff_id = NULL,
                  ${zonePrefix}_ready_by_station_id = NULL,
                  updated_by_staff_id = @actorId,
                  updated_at = @nowUtc
              WHERE id = @orderId
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'nextStatus': nextStatus.wireValue,
              'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
              'nowUtc': nowUtc,
            },
          );
        case KitchenReadinessAction.delayEta:
          await session.execute(
            Sql.named('''
              UPDATE catering_orders
              SET status = @nextStatus,
                  ${zonePrefix}_ready_at = NULL,
                  ${zonePrefix}_ready_by_staff_id = NULL,
                  ${zonePrefix}_ready_by_station_id = NULL,
                  ${zonePrefix}_eta_at = @etaAtUtc,
                  ${zonePrefix}_delay_reason = @delayReason,
                  updated_by_staff_id = @actorId,
                  updated_at = @nowUtc
              WHERE id = @orderId
            '''),
            parameters: <String, Object?>{
              'orderId': TypedValue(Type.uuid, orderId),
              'nextStatus': nextStatus.wireValue,
              'etaAtUtc': etaAtUtc,
              'delayReason': normalizedReason,
              'actorId': TypedValue(Type.uuid, attribution.actingStaffMemberId),
              'nowUtc': nowUtc,
            },
          );
      }

      final summary = switch (request.action) {
        KitchenReadinessAction.markReady =>
          'Marked $zoneLabel food Ready on $orderNumber.',
        KitchenReadinessAction.undoReady =>
          'Undid $zoneLabel Ready on $orderNumber.',
        KitchenReadinessAction.delayEta => normalizedReason == null
            ? 'Logged $zoneLabel Delay ETA (${etaAtUtc!.toIso8601String()}) '
                'on $orderNumber.'
            : 'Logged $zoneLabel Delay ETA (${etaAtUtc!.toIso8601String()}) '
                'on $orderNumber: $normalizedReason',
      };

      await _appendOrderEvent(
        session,
        orderId: orderId,
        eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
        actorStaffMemberId: attribution.actingStaffMemberId,
        stationId: attribution.stationId,
        summary: summary,
        metadata: <String, Object?>{
          'orderNumber': orderNumber,
          'zone': request.zone.wireValue,
          'action': request.action.wireValue,
          'previousStatus': currentStatus.wireValue,
          'status': nextStatus.wireValue,
          if (etaAtUtc != null) 'etaAtUtc': etaAtUtc.toIso8601String(),
          if (normalizedReason != null) 'delayReason': normalizedReason,
        },
        createdAtUtc: nowUtc,
      );

      final detail = (await _loadOrderDetail(session, orderId))!;
      return (detail: detail, previousStatus: currentStatus);
    });

    final detail = result.detail;
    final payload = <String, Object?>{
      'orderId': detail.order.id,
      'orderNumber': detail.order.orderNumber,
      'clientName': detail.order.clientName,
      'status': detail.order.status.wireValue,
      'previousStatus': result.previousStatus.wireValue,
      'zone': request.zone.wireValue,
      'action': request.action.wireValue,
      'actorStaffMemberId': attribution.actingStaffMemberId,
      if (attribution.stationId != null) 'stationId': attribution.stationId,
      if (etaAtUtc != null) 'etaAtUtc': etaAtUtc.toIso8601String(),
      if (normalizedReason != null) 'delayReason': normalizedReason,
      'updatedAtUtc': nowUtc.toIso8601String(),
    };

    _eventBroadcaster
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
        payload: payload,
      )
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
        payload: payload,
      );

    if (request.action == KitchenReadinessAction.delayEta) {
      _eventBroadcaster.publish(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertKitchenDelayEta,
        payload: payload,
      );
    }

    return detail;
  }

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
          SELECT id, pack_item_id, variance_type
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

      final packItemId = existingRows.single[1]! as String;
      final varianceType = existingRows.single[2]! as String;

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
          'packItemId': packItemId,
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
      'packItemId': variance.packItemId,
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

  void _authorizeKitchenAction(ActingStaffAttribution attribution) {
    if (!attribution.actingStaffMember.hasAnyRole(
      const <StaffRole>{
        StaffRole.admin,
        StaffRole.manager,
        StaffRole.cook,
      },
    )) {
      throw CateringOrderException.forbidden(
        'Only Cook, Manager, or Admin Staff Members may update Kitchen '
        'readiness.',
      );
    }
  }

  void _authorizePackagingAction(ActingStaffAttribution attribution) {
    if (!attribution.actingStaffMember.hasAnyRole(
      const <StaffRole>{
        StaffRole.admin,
        StaffRole.manager,
        StaffRole.packager,
      },
    )) {
      throw CateringOrderException.forbidden(
        'Only Packager, Manager, or Admin Staff Members may modify Pack Items.',
      );
    }
  }

  void _broadcastOrderCreated(CateringOrderDetail detail) {
    final payload = <String, Object?>{
      'orderId': detail.order.id,
      'orderNumber': detail.order.orderNumber,
      'status': detail.order.status.wireValue,
      'clientName': detail.order.clientName,
      'handoffAtUtc': detail.order.handoffAtUtc.toUtc().toIso8601String(),
      'packItemCount': detail.packItems.length,
    };
    _eventBroadcaster
      ..publish(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderCreated,
        payload: payload,
      )
      ..publish(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderCreated,
        payload: payload,
      );
  }

  bool _authorizeRead(RequestPrincipal principal) {
    if (principal is IndividualPrincipal) {
      if (principal.staffMember.hasAnyRole(
        const <StaffRole>{StaffRole.admin, StaffRole.manager},
      )) {
        return true;
      }
      if (principal.staffMember.hasAnyRole(
        const <StaffRole>{StaffRole.cook, StaffRole.packager},
      )) {
        return false;
      }
      throw CateringOrderException.forbidden();
    }

    if (principal is StationPrincipal) {
      final view = principal.station?.defaultView;
      if (view == StationDefaultView.kitchen ||
          view == StationDefaultView.packaging) {
        return false;
      }
      throw CateringOrderException.forbidden();
    }

    throw CateringOrderException.forbidden();
  }

  Future<void> _validateInvoicePdfMedia(
    Session session,
    String mediaId,
  ) async {
    final rows = await session.execute(
      Sql.named('''
        SELECT content_type
        FROM media_objects
        WHERE id = @mediaId
      '''),
      parameters: <String, Object?>{
        'mediaId': TypedValue(Type.uuid, mediaId),
      },
    );
    if (rows.isEmpty) {
      throw CateringOrderException.notFound(
        'Invoice PDF media object not found.',
      );
    }

    final contentType =
        MediaContentType.tryFromWireValue(rows.single[0]! as String);
    if (contentType != MediaContentType.pdf) {
      throw CateringOrderException.invalidMediaType(
        'Attached invoice media must have content type application/pdf.',
      );
    }
  }

  Future<Map<String, MenuItem>> _loadMenuItemsWithRules(
    Session session,
    List<String> ids,
  ) async {
    if (ids.isEmpty) {
      return const <String, MenuItem>{};
    }

    final itemRows = await session.execute(
      Sql.named('''
        SELECT
          id,
          name,
          sku_or_invoice_code,
          category,
          default_cold_lead_minutes,
          default_hot_lead_minutes,
          is_active,
          created_at,
          updated_at
        FROM menu_items
        WHERE id = ANY(@ids)
      '''),
      parameters: <String, Object?>{
        'ids': TypedValue(Type.uuidArray, ids),
      },
    );

    final ruleRows = await session.execute(
      Sql.named('''
        SELECT
          id,
          menu_item_id,
          sort_order,
          component_name,
          zone,
          prep_horizon,
          quantity_mode,
          quantity,
          ratio_divisor,
          weight_per_unit,
          unit_label,
          label_template,
          pack_notes
        FROM pack_rules
        WHERE menu_item_id = ANY(@ids)
        ORDER BY menu_item_id ASC, sort_order ASC, id ASC
      '''),
      parameters: <String, Object?>{
        'ids': TypedValue(Type.uuidArray, ids),
      },
    );

    final rulesByItem = <String, List<PackRule>>{};
    for (final row in ruleRows) {
      final menuItemId = row[1]! as String;
      rulesByItem.putIfAbsent(menuItemId, () => <PackRule>[]).add(
            PackRule(
              id: row[0]! as String,
              sortOrder: row[2]! as int,
              componentName: row[3]! as String,
              zone: PackZone.fromWireValue(row[4]! as String),
              prepHorizon: PackPrepHorizon.fromWireValue(row[5]! as String),
              quantityMode: PackQuantityMode.fromWireValue(row[6]! as String),
              quantity: (row[7] as num?)?.toDouble(),
              ratioDivisor: row[8] as int?,
              weightPerUnit: (row[9] as num?)?.toDouble(),
              unitLabel: row[10]! as String,
              labelTemplate: row[11] as String?,
              packNotes: row[12] as String?,
            ),
          );
    }

    final result = <String, MenuItem>{};
    for (final row in itemRows) {
      final id = row[0]! as String;
      result[id] = MenuItem(
        id: id,
        name: row[1]! as String,
        skuOrInvoiceCode: row[2] as String?,
        category: row[3] as String?,
        defaultColdLeadMinutes: row[4] as int?,
        defaultHotLeadMinutes: row[5] as int?,
        isActive: row[6]! as bool,
        packRules: List<PackRule>.unmodifiable(
          rulesByItem[id] ?? const <PackRule>[],
        ),
        createdAtUtc: (row[7]! as DateTime).toUtc(),
        updatedAtUtc: (row[8]! as DateTime).toUtc(),
      );
    }
    return result;
  }

  Future<void> _insertPackItems(
    Session session, {
    required String orderId,
    required List<CalculatedPackItem> items,
    required DateTime nowUtc,
  }) async {
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      await session.execute(
        Sql.named('''
          INSERT INTO pack_items (
            catering_order_id,
            sort_order,
            source_key,
            component_name,
            zone,
            prep_horizon,
            quantity,
            unit_label,
            label_template,
            pack_notes,
            dietary_tags,
            line_special_instructions,
            status,
            is_ad_hoc,
            created_at,
            updated_at
          )
          VALUES (
            @orderId,
            @sortOrder,
            @sourceKey,
            @componentName,
            @zone,
            @prepHorizon,
            @quantity,
            @unitLabel,
            @labelTemplate,
            @packNotes,
            @dietaryTags,
            @lineSpecialInstructions,
            'pending',
            FALSE,
            @nowUtc,
            @nowUtc
          )
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'sortOrder': i,
          'sourceKey': item.sourceKey,
          'componentName': item.componentName,
          'zone': item.zone.wireValue,
          'prepHorizon': item.prepHorizon.wireValue,
          'quantity': item.quantity,
          'unitLabel': item.unitLabel,
          'labelTemplate': item.labelTemplate,
          'packNotes': item.packNotes,
          'dietaryTags': TypedValue(Type.textArray, item.dietaryTags),
          'lineSpecialInstructions': item.lineSpecialInstructions,
          'nowUtc': nowUtc,
        },
      );
    }
  }

  Future<void> _applyPackListDiff(
    Session session, {
    required String orderId,
    required PackListDiffResult diff,
    required String actorStaffMemberId,
    required DateTime nowUtc,
  }) async {
    if (diff.deletedItemIds.isNotEmpty) {
      await session.execute(
        Sql.named('''
          DELETE FROM pack_items
          WHERE catering_order_id = @orderId
            AND id = ANY(@ids)
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'ids': TypedValue(Type.uuidArray, diff.deletedItemIds),
        },
      );
    }

    for (final preserved in diff.preservedItems) {
      if (preserved.existing.sortOrder != preserved.sortOrder) {
        await session.execute(
          Sql.named('''
            UPDATE pack_items
            SET sort_order = @sortOrder
            WHERE id = @id AND catering_order_id = @orderId
          '''),
          parameters: <String, Object?>{
            'id': TypedValue(Type.uuid, preserved.existing.id),
            'orderId': TypedValue(Type.uuid, orderId),
            'sortOrder': preserved.sortOrder,
          },
        );
      }
    }

    for (final updated in diff.updatedItems) {
      await session.execute(
        Sql.named('''
          UPDATE pack_items
          SET sort_order = @sortOrder,
              source_key = @sourceKey,
              component_name = @componentName,
              zone = @zone,
              prep_horizon = @prepHorizon,
              quantity = @quantity,
              unit_label = @unitLabel,
              label_template = @labelTemplate,
              pack_notes = @packNotes,
              dietary_tags = @dietaryTags,
              line_special_instructions = @lineSpecialInstructions,
              status = @status,
              previous_quantity = @previousQuantity,
              delta_quantity = @deltaQuantity,
              previous_summary = @previousSummary,
              is_mid_flight_addition = @isMidFlightAddition,
              removed_acknowledged = @removedAcknowledged,
              removed_acknowledged_at = CASE
                WHEN @removedAcknowledged THEN removed_acknowledged_at
                ELSE NULL
              END,
              removed_acknowledged_by_staff_id = CASE
                WHEN @removedAcknowledged THEN removed_acknowledged_by_staff_id
                ELSE NULL
              END,
              removed_acknowledged_by_station_id = CASE
                WHEN @removedAcknowledged THEN removed_acknowledged_by_station_id
                ELSE NULL
              END,
              updated_at = @nowUtc
          WHERE id = @id AND catering_order_id = @orderId
        '''),
        parameters: <String, Object?>{
          'id': TypedValue(Type.uuid, updated.existingId),
          'orderId': TypedValue(Type.uuid, orderId),
          'sortOrder': updated.sortOrder,
          'sourceKey': updated.sourceKey,
          'componentName': updated.componentName,
          'zone': updated.zone.wireValue,
          'prepHorizon': updated.prepHorizon.wireValue,
          'quantity': updated.quantity,
          'unitLabel': updated.unitLabel,
          'labelTemplate': updated.labelTemplate,
          'packNotes': updated.packNotes,
          'dietaryTags': TypedValue(Type.textArray, updated.dietaryTags),
          'lineSpecialInstructions': updated.lineSpecialInstructions,
          'status': updated.status.wireValue,
          'previousQuantity': updated.previousQuantity,
          'deltaQuantity': updated.deltaQuantity,
          'previousSummary': updated.previousSummary,
          'isMidFlightAddition': updated.isMidFlightAddition,
          'removedAcknowledged': updated.removedAcknowledged,
          'nowUtc': nowUtc,
        },
      );
    }

    for (final added in diff.addedItems) {
      final item = added.calculated;
      await session.execute(
        Sql.named('''
          INSERT INTO pack_items (
            catering_order_id,
            sort_order,
            source_key,
            component_name,
            zone,
            prep_horizon,
            quantity,
            unit_label,
            label_template,
            pack_notes,
            dietary_tags,
            line_special_instructions,
            status,
            is_ad_hoc,
            is_mid_flight_addition,
            created_by_staff_id,
            created_at,
            updated_at
          )
          VALUES (
            @orderId,
            @sortOrder,
            @sourceKey,
            @componentName,
            @zone,
            @prepHorizon,
            @quantity,
            @unitLabel,
            @labelTemplate,
            @packNotes,
            @dietaryTags,
            @lineSpecialInstructions,
            'pending',
            FALSE,
            @isMidFlightAddition,
            @actorId,
            @nowUtc,
            @nowUtc
          )
        '''),
        parameters: <String, Object?>{
          'orderId': TypedValue(Type.uuid, orderId),
          'sortOrder': added.sortOrder,
          'sourceKey': item.sourceKey,
          'componentName': item.componentName,
          'zone': item.zone.wireValue,
          'prepHorizon': item.prepHorizon.wireValue,
          'quantity': item.quantity,
          'unitLabel': item.unitLabel,
          'labelTemplate': item.labelTemplate,
          'packNotes': item.packNotes,
          'dietaryTags': TypedValue(Type.textArray, item.dietaryTags),
          'lineSpecialInstructions': item.lineSpecialInstructions,
          'isMidFlightAddition': added.isMidFlightAddition,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
    }
  }

  Future<void> _appendOrderEvent(
    Session session, {
    required String orderId,
    required String eventType,
    required String actorStaffMemberId,
    required String summary,
    required Map<String, Object?> metadata,
    required DateTime createdAtUtc,
    String? stationId,
  }) async {
    await session.execute(
      Sql.named('''
        INSERT INTO catering_order_events (
          catering_order_id,
          event_type,
          actor_staff_member_id,
          station_id,
          summary,
          metadata,
          created_at
        )
        VALUES (
          @orderId,
          @eventType,
          @actorStaffMemberId,
          @stationId,
          @summary,
          @metadata::JSONB,
          @createdAtUtc
        )
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
        'eventType': eventType,
        'actorStaffMemberId': TypedValue(Type.uuid, actorStaffMemberId),
        'stationId': TypedValue<String>(Type.uuid, stationId),
        'summary': summary,
        'metadata': jsonEncode(metadata),
        'createdAtUtc': createdAtUtc,
      },
    );
  }

  Future<CateringOrderDetail?> _loadOrderDetail(
    Session session,
    String orderId,
  ) async {
    final orderRows = await session.execute(
      Sql.named('''
        $_orderSummarySelectSql
        WHERE o.id = @orderId
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
      },
    );
    if (orderRows.isEmpty) {
      return null;
    }

    final summary = _mapOrderSummary(orderRows.single);

    final lineRows = await session.execute(
      Sql.named('''
        SELECT
          id,
          sort_order,
          menu_item_id,
          menu_item_name_snapshot,
          quantity,
          dietary_tags,
          special_instructions
        FROM catering_order_lines
        WHERE catering_order_id = @orderId
        ORDER BY sort_order ASC, id ASC
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
      },
    );
    final lines = lineRows
        .map(
          (row) => CateringOrderLine(
            id: row[0]! as String,
            sortOrder: row[1]! as int,
            menuItemId: row[2]! as String,
            menuItemName: row[3]! as String,
            quantity: row[4]! as int,
            dietaryTags: _readTextArray(row[5]),
            specialInstructions: row[6] as String?,
          ),
        )
        .toList(growable: false);

    final packItems = await _loadPackItems(session, orderId);
    final variances = await _loadVariances(session, orderId);

    return CateringOrderDetail(
      order: summary,
      lines: lines,
      packItems: packItems,
      variances: variances,
    );
  }

  Future<List<CateringVariance>> _loadVariances(
    Session session,
    String orderId, {
    String? varianceId,
  }) async {
    final whereExtra = varianceId == null ? '' : 'AND v.id = @varianceId';
    final rows = await session.execute(
      Sql.named('''
        SELECT
          v.id,
          v.catering_order_id,
          v.pack_item_id,
          p.component_name,
          v.variance_type,
          v.reason,
          v.substitution_note,
          v.staff_member_id,
          actor.display_name,
          v.station_id,
          v.status,
          v.resolved_by_staff_id,
          resolver.display_name,
          v.resolved_at,
          v.resolution_note,
          v.created_at,
          v.updated_at
        FROM variances v
        LEFT JOIN pack_items p ON p.id = v.pack_item_id
        LEFT JOIN staff_members actor ON actor.id = v.staff_member_id
        LEFT JOIN staff_members resolver ON resolver.id = v.resolved_by_staff_id
        WHERE v.catering_order_id = @orderId
          $whereExtra
        ORDER BY v.created_at ASC, v.id ASC
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
        if (varianceId != null) 'varianceId': TypedValue(Type.uuid, varianceId),
      },
    );
    return rows
        .map(
          (row) => CateringVariance(
            id: row[0]! as String,
            cateringOrderId: row[1]! as String,
            packItemId: row[2]! as String,
            packItemComponentName: row[3] as String?,
            varianceType: VarianceType.fromWireValue(row[4]! as String),
            reason: row[5]! as String,
            substitutionNote: row[6] as String?,
            staffMemberId: row[7] as String?,
            staffMemberName: row[8] as String?,
            stationId: row[9] as String?,
            status: VarianceStatus.fromWireValue(row[10]! as String),
            resolvedByStaffId: row[11] as String?,
            resolvedByStaffName: row[12] as String?,
            resolvedAtUtc: (row[13] as DateTime?)?.toUtc(),
            resolutionNote: row[14] as String?,
            createdAtUtc: (row[15]! as DateTime).toUtc(),
            updatedAtUtc: (row[16]! as DateTime).toUtc(),
          ),
        )
        .toList(growable: false);
  }

  Future<List<PackItem>> _loadPackItems(
    Session session,
    String orderId,
  ) async {
    final packItemRows = await session.execute(
      Sql.named('''
        SELECT
          id,
          sort_order,
          source_key,
          component_name,
          zone,
          prep_horizon,
          quantity,
          unit_label,
          label_template,
          pack_notes,
          dietary_tags,
          line_special_instructions,
          status,
          is_ad_hoc,
          previous_quantity,
          delta_quantity,
          previous_summary,
          is_mid_flight_addition,
          removed_acknowledged,
          removed_acknowledged_at,
          removed_acknowledged_by_staff_id,
          removed_acknowledged_by_station_id,
          updated_by_staff_id,
          updated_by_station_id,
          created_at,
          updated_at
        FROM pack_items
        WHERE catering_order_id = @orderId
        ORDER BY sort_order ASC, id ASC
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
      },
    );
    return packItemRows
        .map(
          (row) => PackItem(
            id: row[0]! as String,
            sortOrder: row[1]! as int,
            sourceKey: row[2] as String?,
            componentName: row[3]! as String,
            zone: PackZone.fromWireValue(row[4]! as String),
            prepHorizon: PackPrepHorizon.fromWireValue(row[5]! as String),
            quantity: (row[6]! as num).toDouble(),
            unitLabel: row[7]! as String,
            labelTemplate: row[8] as String?,
            packNotes: row[9] as String?,
            dietaryTags: _readTextArray(row[10]),
            lineSpecialInstructions: row[11] as String?,
            status: PackItemStatus.fromWireValue(row[12]! as String),
            isAdHoc: row[13]! as bool,
            previousQuantity: (row[14] as num?)?.toDouble(),
            deltaQuantity: (row[15] as num?)?.toDouble(),
            previousSummary: row[16] as String?,
            isMidFlightAddition: row[17]! as bool,
            removedAcknowledged: row[18]! as bool,
            removedAcknowledgedAtUtc: (row[19] as DateTime?)?.toUtc(),
            removedAcknowledgedByStaffId: row[20] as String?,
            removedAcknowledgedByStationId: row[21] as String?,
            updatedByStaffId: row[22] as String?,
            updatedByStationId: row[23] as String?,
            createdAtUtc: (row[24]! as DateTime).toUtc(),
            updatedAtUtc: (row[25]! as DateTime).toUtc(),
          ),
        )
        .toList(growable: false);
  }

  CateringOrderSummary _mapOrderSummary(ResultRow row) {
    final invoicePdfMediaId = row[22] as String?;
    return CateringOrderSummary(
      id: row[0]! as String,
      orderNumber: row[1]! as String,
      status: CateringOrderStatus.fromWireValue(row[2]! as String),
      clientName: row[3]! as String,
      clientContactName: row[4] as String?,
      clientPhone: row[5] as String?,
      fulfillmentType: FulfillmentType.fromWireValue(row[6]! as String),
      deliveryAddress: row[7] as String?,
      handoffAtUtc: (row[8]! as DateTime).toUtc(),
      coldReadyTargetAtUtc: (row[9]! as DateTime).toUtc(),
      hotReadyTargetAtUtc: (row[10]! as DateTime).toUtc(),
      coldReadyAtUtc: (row[11] as DateTime?)?.toUtc(),
      coldReadyByStaffId: row[12] as String?,
      coldReadyByStationId: row[13] as String?,
      coldEtaAtUtc: (row[14] as DateTime?)?.toUtc(),
      coldDelayReason: row[15] as String?,
      hotReadyAtUtc: (row[16] as DateTime?)?.toUtc(),
      hotReadyByStaffId: row[17] as String?,
      hotReadyByStationId: row[18] as String?,
      hotEtaAtUtc: (row[19] as DateTime?)?.toUtc(),
      hotDelayReason: row[20] as String?,
      externalInvoiceRef: row[21] as String?,
      invoicePdfMediaId: invoicePdfMediaId,
      invoicePdfDownloadUrl: invoicePdfMediaId == null
          ? null
          : mediaContentPath(invoicePdfMediaId),
      dietaryTags: _readTextArray(row[23]),
      specialInstructions: row[24] as String?,
      cancelledAtUtc: (row[25] as DateTime?)?.toUtc(),
      cancellationReason: row[26] as String?,
      createdAtUtc: (row[27]! as DateTime).toUtc(),
      updatedAtUtc: (row[28]! as DateTime).toUtc(),
      lineCount: row[29]! as int,
      packItemCount: row[30]! as int,
      handoffLocalDate: row[31] as String?,
      packedAtUtc: (row[32] as DateTime?)?.toUtc(),
      packedByStaffId: row[33] as String?,
      packedStationId: row[34] as String?,
      packedContainerCount: row[35] as int?,
      packedHotContainers: row[36] as int?,
      packedColdContainers: row[37] as int?,
      packedDryContainers: row[38] as int?,
      openVarianceCount: row[39]! as int,
    );
  }
}

List<String> _readTextArray(Object? raw) {
  if (raw == null) return const <String>[];
  if (raw is List) {
    return raw.map((item) => item.toString()).toList(growable: false);
  }
  return const <String>[];
}

List<String> _normalizeTagList(List<String> rawTags) {
  final seen = <String>{};
  final normalized = <String>[];
  for (final raw in rawTags) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final key = trimmed.toLowerCase();
    if (seen.add(key)) {
      normalized.add(trimmed);
    }
  }
  return List<String>.unmodifiable(normalized);
}

String? _normalizeOptionalString(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool _isValidIsoDate(String value) {
  if (!_isoDatePattern.hasMatch(value)) return false;
  final parts = value.split('-');
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  final day = int.tryParse(parts[2]);
  if (year == null || month == null || day == null) return false;
  final parsed = DateTime.utc(year, month, day);
  return parsed.year == year && parsed.month == month && parsed.day == day;
}
