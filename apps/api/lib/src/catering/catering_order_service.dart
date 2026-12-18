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
    Clock? clock,
  })  : _pool = pool,
        _eventBroadcaster = eventBroadcaster,
        _packRuleCalculator = packRuleCalculator,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final EventBroadcaster _eventBroadcaster;
  final PackRuleCalculator _packRuleCalculator;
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
      ) AS pack_item_count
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

  Future<void> _appendOrderEvent(
    Session session, {
    required String orderId,
    required String eventType,
    required String actorStaffMemberId,
    required String summary,
    required Map<String, Object?> metadata,
    required DateTime createdAtUtc,
  }) async {
    await session.execute(
      Sql.named('''
        INSERT INTO catering_order_events (
          catering_order_id,
          event_type,
          actor_staff_member_id,
          summary,
          metadata,
          created_at
        )
        VALUES (
          @orderId,
          @eventType,
          @actorStaffMemberId,
          @summary,
          @metadata::JSONB,
          @createdAtUtc
        )
      '''),
      parameters: <String, Object?>{
        'orderId': TypedValue(Type.uuid, orderId),
        'eventType': eventType,
        'actorStaffMemberId': TypedValue(Type.uuid, actorStaffMemberId),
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
    final packItems = packItemRows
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
            createdAtUtc: (row[14]! as DateTime).toUtc(),
            updatedAtUtc: (row[15]! as DateTime).toUtc(),
          ),
        )
        .toList(growable: false);

    return CateringOrderDetail(
      order: summary,
      lines: lines,
      packItems: packItems,
    );
  }

  CateringOrderSummary _mapOrderSummary(ResultRow row) {
    final invoicePdfMediaId = row[12] as String?;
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
      externalInvoiceRef: row[11] as String?,
      invoicePdfMediaId: invoicePdfMediaId,
      invoicePdfDownloadUrl: invoicePdfMediaId == null
          ? null
          : mediaContentPath(invoicePdfMediaId),
      dietaryTags: _readTextArray(row[13]),
      specialInstructions: row[14] as String?,
      cancelledAtUtc: (row[15] as DateTime?)?.toUtc(),
      cancellationReason: row[16] as String?,
      createdAtUtc: (row[17]! as DateTime).toUtc(),
      updatedAtUtc: (row[18]! as DateTime).toUtc(),
      lineCount: row[19]! as int,
      packItemCount: row[20]! as int,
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
