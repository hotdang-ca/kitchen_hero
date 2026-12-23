part of '../app_test_harness.dart';

mixin _InMemoryCateringMixin on _InMemoryTransportBase {
  @override
  Future<List<MenuItem>> listMenuItems({
    required String accessToken,
    bool includeInactive = false,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final items = _menuItemsById.values
        .where((item) => includeInactive || item.isActive)
        .toList()
      ..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return nameCmp != 0 ? nameCmp : a.id.compareTo(b.id);
      });
    return items;
  }

  @override
  Future<MenuItem> fetchMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final item = _menuItemsById[menuItemId];
    if (item == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    return item;
  }

  @override
  Future<MenuItem> createMenuItem({
    required String accessToken,
    required CreateMenuItemRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    _validateMenuItemOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final id = 'menu-item-${++_menuItemSequence}';
    final nowUtc = fakeNowUtc.add(Duration(minutes: _menuItemSequence));
    final rules = <PackRule>[
      for (var i = 0; i < request.packRules.length; i++)
        _buildFakePackRule(request.packRules[i], sortOrder: i),
    ];
    final created = MenuItem(
      id: id,
      name: request.name.trim(),
      skuOrInvoiceCode: _trimOrNull(request.skuOrInvoiceCode),
      category: _trimOrNull(request.category),
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
      isActive: true,
      packRules: rules,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    _menuItemsById[id] = created;
    return created;
  }

  @override
  Future<MenuItem> updateMenuItem({
    required String accessToken,
    required String menuItemId,
    required UpdateMenuItemRequest request,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _menuItemsById[menuItemId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    _validateMenuItemOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final rules = <PackRule>[
      for (var i = 0; i < request.packRules.length; i++)
        _buildFakePackRule(request.packRules[i], sortOrder: i),
    ];
    final updated = MenuItem(
      id: existing.id,
      name: request.name.trim(),
      skuOrInvoiceCode: _trimOrNull(request.skuOrInvoiceCode),
      category: _trimOrNull(request.category),
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
      isActive: existing.isActive,
      packRules: rules,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    _menuItemsById[menuItemId] = updated;
    return updated;
  }

  @override
  Future<MenuItem> deactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    return _setFakeMenuItemActive(
      accessToken: accessToken,
      menuItemId: menuItemId,
      isActive: false,
    );
  }

  @override
  Future<MenuItem> reactivateMenuItem({
    required String accessToken,
    required String menuItemId,
  }) async {
    return _setFakeMenuItemActive(
      accessToken: accessToken,
      menuItemId: menuItemId,
      isActive: true,
    );
  }

  Future<MenuItem> _setFakeMenuItemActive({
    required String accessToken,
    required String menuItemId,
    required bool isActive,
  }) async {
    _requireAdminAccessToken(accessToken);
    final existing = _menuItemsById[menuItemId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Menu Item not found.',
        ),
      );
    }
    final updated = MenuItem(
      id: existing.id,
      name: existing.name,
      skuOrInvoiceCode: existing.skuOrInvoiceCode,
      category: existing.category,
      defaultColdLeadMinutes: existing.defaultColdLeadMinutes,
      defaultHotLeadMinutes: existing.defaultHotLeadMinutes,
      isActive: isActive,
      packRules: existing.packRules,
      createdAtUtc: existing.createdAtUtc,
      updatedAtUtc: fakeNowUtc.add(Duration(minutes: ++_tokenSequence)),
    );
    _menuItemsById[menuItemId] = updated;
    return updated;
  }

  PackRule _buildFakePackRule(PackRuleInput input, {required int sortOrder}) {
    return PackRule(
      id: 'pack-rule-${++_packRuleSequence}',
      sortOrder: sortOrder,
      componentName: input.componentName.trim(),
      zone: input.zone,
      prepHorizon: input.prepHorizon,
      quantityMode: input.quantityMode,
      quantity: input.quantity,
      ratioDivisor: input.ratioDivisor,
      weightPerUnit: input.weightPerUnit,
      unitLabel: input.unitLabel.trim(),
      labelTemplate: _trimOrNull(input.labelTemplate),
      packNotes: _trimOrNull(input.packNotes),
    );
  }

  void _validateMenuItemOrThrow({
    required String name,
    required List<PackRuleInput> packRules,
    int? defaultColdLeadMinutes,
    int? defaultHotLeadMinutes,
  }) {
    final validation = validateMenuItemInputDetailed(
      name: name,
      packRules: packRules,
      defaultColdLeadMinutes: defaultColdLeadMinutes,
      defaultHotLeadMinutes: defaultHotLeadMinutes,
    );
    if (validation != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validation.isPackRuleError
              ? ApiErrorCodes.invalidPackRule
              : ApiErrorCodes.validationError,
          message: validation.message,
        ),
      );
    }
  }

  String? _trimOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<CateringOrderListResponse> listCateringOrders({
    required String token,
    CateringOrderDateWindow? window,
    String? date,
    CateringOrderStatus? status,
  }) async {
    final canViewAll = _authorizeCateringOrderRead(token);
    final todayStr = _formatUtcDate(fakeNowUtc);
    final trimmedDate = _trimOrNull(date);

    final filtered = <CateringOrderSummary>[];
    for (final detail in _cateringOrdersById.values) {
      final order = detail.order;
      if (!canViewAll && !order.status.isOperationalActive) {
        continue;
      }
      if (status != null && order.status != status) {
        continue;
      }
      final orderDateStr = _formatUtcDate(order.handoffAtUtc);
      if (trimmedDate != null) {
        if (orderDateStr != trimmedDate) continue;
      } else if (window != null) {
        switch (window) {
          case CateringOrderDateWindow.today:
            if (orderDateStr != todayStr) continue;
          case CateringOrderDateWindow.tomorrowPlus:
            if (orderDateStr.compareTo(todayStr) <= 0) continue;
          case CateringOrderDateWindow.allUpcoming:
            if (orderDateStr.compareTo(todayStr) < 0) continue;
          case CateringOrderDateWindow.all:
            break;
        }
      }
      filtered.add(order);
    }

    filtered.sort((a, b) => a.handoffAtUtc.compareTo(b.handoffAtUtc));

    return CateringOrderListResponse(
      bistroTimezone: 'America/Winnipeg',
      bistroLocalDate: todayStr,
      defaultColdLeadMinutes: defaultColdLeadMinutes,
      defaultHotLeadMinutes: defaultHotLeadMinutes,
      orders: filtered,
    );
  }

  @override
  Future<CateringOrderDetail> fetchCateringOrder({
    required String token,
    required String orderId,
  }) async {
    final canViewAll = _authorizeCateringOrderRead(token);
    final detail = _cateringOrdersById[orderId];
    if (detail == null ||
        (!canViewAll && !detail.order.status.isOperationalActive)) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    return detail;
  }

  @override
  Future<CateringOrderDetail> createCateringOrder({
    required String accessToken,
    required CreateCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );

    final validationError = validateCreateCateringOrderRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final pdfId = _trimOrNull(request.invoicePdfMediaId);
    if (pdfId != null) {
      final media = _mediaById[pdfId];
      if (media == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Invoice PDF media object not found.',
          ),
        );
      }
      if (media.summary.contentType != MediaContentType.pdf) {
        throw const ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.invalidMediaType,
            message:
                'Attached invoice media must have content type application/pdf.',
          ),
        );
      }
    }

    final resolvedItems = <MenuItem>[];
    for (final line in request.lines) {
      final item = _menuItemsById[line.menuItemId];
      if (item == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Menu Item not found.',
          ),
        );
      }
      if (!item.isActive) {
        throw ApiException(
          statusCode: 400,
          error: ApiError(
            code: ApiErrorCodes.menuItemInactive,
            message: 'Menu Item "${item.name}" is inactive.',
          ),
        );
      }
      resolvedItems.add(item);
    }

    final defaultTargets = computeDefaultReadyTargets(
      handoffAtUtc: request.handoffAtUtc,
      bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
      bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
      lineLeadTimes: resolvedItems.map(
        (item) => (
          defaultColdLeadMinutes: item.defaultColdLeadMinutes,
          defaultHotLeadMinutes: item.defaultHotLeadMinutes,
        ),
      ),
    );

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final orderSeq = ++_cateringOrderSequence;
    final orderId = 'catering-order-$orderSeq';
    final orderNumber = 'CO-$orderSeq';

    final lines = <CateringOrderLine>[];
    final calcLines = <PackCalculationLine>[];
    for (var i = 0; i < request.lines.length; i++) {
      final input = request.lines[i];
      final item = resolvedItems[i];
      lines.add(
        CateringOrderLine(
          id: 'order-line-${++_cateringOrderLineSequence}',
          sortOrder: i,
          menuItemId: item.id,
          menuItemName: item.name,
          quantity: input.quantity,
          dietaryTags: input.dietaryTags,
          specialInstructions: _trimOrNull(input.specialInstructions),
        ),
      );
      calcLines.add(
        PackCalculationLine(
          orderLineQuantity: input.quantity,
          packRules: item.packRules.map((r) => r.toInput()).toList(),
          dietaryTags: input.dietaryTags,
          lineSpecialInstructions: _trimOrNull(input.specialInstructions),
        ),
      );
    }

    final packItems = request.status == CateringOrderStatus.scheduled
        ? const PackRuleCalculator()
            .calculate(calcLines)
            .asMap()
            .entries
            .map(
              (entry) => PackItem(
                id: 'pack-item-${++_packItemSequence}',
                sortOrder: entry.key,
                sourceKey: entry.value.sourceKey,
                componentName: entry.value.componentName,
                zone: entry.value.zone,
                prepHorizon: entry.value.prepHorizon,
                quantity: entry.value.quantity,
                unitLabel: entry.value.unitLabel,
                labelTemplate: entry.value.labelTemplate,
                packNotes: entry.value.packNotes,
                dietaryTags: entry.value.dietaryTags,
                lineSpecialInstructions: entry.value.lineSpecialInstructions,
                status: PackItemStatus.pending,
                isAdHoc: false,
                createdAtUtc: nowUtc,
                updatedAtUtc: nowUtc,
              ),
            )
            .toList(growable: false)
        : const <PackItem>[];

    final detail = CateringOrderDetail(
      order: CateringOrderSummary(
        id: orderId,
        orderNumber: orderNumber,
        status: request.status,
        clientName: request.clientName.trim(),
        clientContactName: _trimOrNull(request.clientContactName),
        clientPhone: _trimOrNull(request.clientPhone),
        fulfillmentType: request.fulfillmentType,
        deliveryAddress: _trimOrNull(request.deliveryAddress),
        handoffAtUtc: request.handoffAtUtc.toUtc(),
        handoffLocalDate: _formatUtcDate(request.handoffAtUtc),
        coldReadyTargetAtUtc: request.coldReadyTargetAtUtc?.toUtc() ??
            defaultTargets.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: request.hotReadyTargetAtUtc?.toUtc() ??
            defaultTargets.hotReadyTargetAtUtc,
        externalInvoiceRef: _trimOrNull(request.externalInvoiceRef),
        invoicePdfMediaId: pdfId,
        invoicePdfDownloadUrl: pdfId == null ? null : mediaContentPath(pdfId),
        dietaryTags: request.dietaryTags,
        specialInstructions: _trimOrNull(request.specialInstructions),
        lineCount: lines.length,
        packItemCount: packItems.length,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: lines,
      packItems: packItems,
    );

    _cateringOrdersById[orderId] = detail;
    return detail;
  }

  @override
  Future<CateringOrderDetail> publishCateringOrder({
    required String accessToken,
    required String orderId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.draft) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Only draft Catering Orders can be published.',
        ),
      );
    }

    final calcLines = existing.lines.map((line) {
      final item = _menuItemsById[line.menuItemId]!;
      return PackCalculationLine(
        orderLineQuantity: line.quantity,
        packRules: item.packRules.map((r) => r.toInput()).toList(),
        dietaryTags: line.dietaryTags,
        lineSpecialInstructions: line.specialInstructions,
      );
    }).toList(growable: false);

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final packItems = const PackRuleCalculator()
        .calculate(calcLines)
        .asMap()
        .entries
        .map(
          (entry) => PackItem(
            id: 'pack-item-${++_packItemSequence}',
            sortOrder: entry.key,
            sourceKey: entry.value.sourceKey,
            componentName: entry.value.componentName,
            zone: entry.value.zone,
            prepHorizon: entry.value.prepHorizon,
            quantity: entry.value.quantity,
            unitLabel: entry.value.unitLabel,
            labelTemplate: entry.value.labelTemplate,
            packNotes: entry.value.packNotes,
            dietaryTags: entry.value.dietaryTags,
            lineSpecialInstructions: entry.value.lineSpecialInstructions,
            status: PackItemStatus.pending,
            isAdHoc: false,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        )
        .toList(growable: false);

    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: CateringOrderStatus.scheduled,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: packItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: packItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> cancelCateringOrder({
    required String accessToken,
    required String orderId,
    required CancelCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final trimmedReason = request.reason.trim();
    if (trimmedReason.isEmpty) {
      throw const ApiException(
        statusCode: 400,
        error: ApiError(
          code: ApiErrorCodes.validationError,
          message: 'Cancellation reason is required.',
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status == CateringOrderStatus.cancelled) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderAlreadyCancelled,
          message: 'Catering Order is already cancelled.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: CateringOrderStatus.cancelled,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: existing.packItems.length,
        cancelledAtUtc: nowUtc,
        cancellationReason: trimmedReason,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: existing.packItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  /// Test-only helper for Seam 2 widget flows to transition a seeded order
  /// into `in_prep` or `packed` (and optionally mark items `packed`) prior to
  /// testing mid-flight edits and `packed` reopen confirmation.
  void setCateringOrderStatusForTest({
    required String orderId,
    required CateringOrderStatus status,
    bool markAllPackItemsPacked = false,
  }) {
    final existing = _cateringOrdersById[orderId]!;
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updatedItems = markAllPackItemsPacked
        ? existing.packItems
            .map(
              (item) => PackItem(
                id: item.id,
                sortOrder: item.sortOrder,
                sourceKey: item.sourceKey,
                componentName: item.componentName,
                zone: item.zone,
                prepHorizon: item.prepHorizon,
                quantity: item.quantity,
                unitLabel: item.unitLabel,
                labelTemplate: item.labelTemplate,
                packNotes: item.packNotes,
                dietaryTags: item.dietaryTags,
                lineSpecialInstructions: item.lineSpecialInstructions,
                status: PackItemStatus.packed,
                isAdHoc: item.isAdHoc,
                createdAtUtc: item.createdAtUtc,
                updatedAtUtc: nowUtc,
              ),
            )
            .toList(growable: false)
        : existing.packItems;

    _cateringOrdersById[orderId] = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: updatedItems.length,
        cancelledAtUtc: existing.order.cancelledAtUtc,
        cancellationReason: existing.order.cancellationReason,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: updatedItems,
    );
  }

  @override
  Future<CateringOrderDetail> updateCateringOrder({
    required String accessToken,
    required String orderId,
    required UpdateCateringOrderRequest request,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateCateringOrderRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (!existing.order.status.isEditable) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Catering Order cannot be edited.',
        ),
      );
    }
    final reopenedFromPacked =
        existing.order.status == CateringOrderStatus.packed;
    if (reopenedFromPacked && !request.confirmReopenPacked) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderReopenConfirmationRequired,
          message: 'Confirm reopening packed order before applying edits.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final lines = <CateringOrderLine>[];
    final calcLines = <PackCalculationLine>[];
    final lineLeads =
        <({int? defaultColdLeadMinutes, int? defaultHotLeadMinutes})>[];

    for (var i = 0; i < request.lines.length; i++) {
      final lineInput = request.lines[i];
      final menuItem = _menuItemsById[lineInput.menuItemId];
      if (menuItem == null) {
        throw const ApiException(
          statusCode: 404,
          error: ApiError(
            code: ApiErrorCodes.notFound,
            message: 'Menu Item not found.',
          ),
        );
      }
      lines.add(
        CateringOrderLine(
          id: 'order-line-${++_cateringOrderSequence}',
          sortOrder: i,
          menuItemId: menuItem.id,
          menuItemName: menuItem.name,
          quantity: lineInput.quantity,
          dietaryTags: lineInput.dietaryTags,
          specialInstructions: lineInput.specialInstructions,
        ),
      );
      lineLeads.add(
        (
          defaultColdLeadMinutes: menuItem.defaultColdLeadMinutes,
          defaultHotLeadMinutes: menuItem.defaultHotLeadMinutes,
        ),
      );
      calcLines.add(
        PackCalculationLine(
          orderLineQuantity: lineInput.quantity,
          packRules: menuItem.packRules
              .map((rule) => rule.toInput())
              .toList(growable: false),
          dietaryTags: lineInput.dietaryTags,
          lineSpecialInstructions: lineInput.specialInstructions,
        ),
      );
    }

    final defaultTargets = computeDefaultReadyTargets(
      handoffAtUtc: request.handoffAtUtc,
      bistroDefaultColdLeadMinutes: defaultColdLeadMinutes,
      bistroDefaultHotLeadMinutes: defaultHotLeadMinutes,
      lineLeadTimes: lineLeads,
    );

    var nextPackItems = existing.packItems;
    if (existing.order.status != CateringOrderStatus.draft) {
      const calculator = PackRuleCalculator();
      const differ = PackListDiffer();
      final calculated = calculator.calculate(calcLines);
      final diff = differ.diff(
        existingItems: existing.packItems,
        calculatedItems: calculated,
        orderStatus: existing.order.status,
      );

      final merged = <PackItem>[];
      for (final preserved in diff.preservedItems) {
        final item = preserved.existing;
        merged.add(
          PackItem(
            id: item.id,
            sortOrder: preserved.sortOrder,
            sourceKey: item.sourceKey,
            componentName: item.componentName,
            zone: item.zone,
            prepHorizon: item.prepHorizon,
            quantity: item.quantity,
            unitLabel: item.unitLabel,
            labelTemplate: item.labelTemplate,
            packNotes: item.packNotes,
            dietaryTags: item.dietaryTags,
            lineSpecialInstructions: item.lineSpecialInstructions,
            status: item.status,
            isAdHoc: item.isAdHoc,
            previousQuantity: item.previousQuantity,
            deltaQuantity: item.deltaQuantity,
            previousSummary: item.previousSummary,
            isMidFlightAddition: item.isMidFlightAddition,
            removedAcknowledged: item.removedAcknowledged,
            removedAcknowledgedAtUtc: item.removedAcknowledgedAtUtc,
            removedAcknowledgedByStaffId: item.removedAcknowledgedByStaffId,
            removedAcknowledgedByStationId: item.removedAcknowledgedByStationId,
            updatedByStaffId: item.updatedByStaffId,
            updatedByStationId: item.updatedByStationId,
            createdAtUtc: item.createdAtUtc,
            updatedAtUtc: item.updatedAtUtc,
          ),
        );
      }
      for (final upd in diff.updatedItems) {
        final orig = existing.packItems.firstWhere(
          (e) => e.id == upd.existingId,
        );
        merged.add(
          PackItem(
            id: upd.existingId,
            sortOrder: upd.sortOrder,
            sourceKey: upd.sourceKey,
            componentName: upd.componentName,
            zone: upd.zone,
            prepHorizon: upd.prepHorizon,
            quantity: upd.quantity,
            unitLabel: upd.unitLabel,
            labelTemplate: upd.labelTemplate,
            packNotes: upd.packNotes,
            dietaryTags: upd.dietaryTags,
            lineSpecialInstructions: upd.lineSpecialInstructions,
            status: upd.status,
            isAdHoc: false,
            previousQuantity: upd.previousQuantity,
            deltaQuantity: upd.deltaQuantity,
            previousSummary: upd.previousSummary,
            isMidFlightAddition: upd.isMidFlightAddition,
            removedAcknowledged: upd.removedAcknowledged,
            createdAtUtc: orig.createdAtUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      for (final added in diff.addedItems) {
        final calc = added.calculated;
        merged.add(
          PackItem(
            id: 'pack-item-${++_cateringOrderSequence}',
            sortOrder: added.sortOrder,
            sourceKey: calc.sourceKey,
            componentName: calc.componentName,
            zone: calc.zone,
            prepHorizon: calc.prepHorizon,
            quantity: calc.quantity,
            unitLabel: calc.unitLabel,
            labelTemplate: calc.labelTemplate,
            packNotes: calc.packNotes,
            dietaryTags: calc.dietaryTags,
            lineSpecialInstructions: calc.lineSpecialInstructions,
            status: PackItemStatus.pending,
            isAdHoc: false,
            isMidFlightAddition: added.isMidFlightAddition,
            createdAtUtc: nowUtc,
            updatedAtUtc: nowUtc,
          ),
        );
      }
      merged.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      nextPackItems = List<PackItem>.unmodifiable(merged);
    }

    final nextStatus =
        reopenedFromPacked ? CateringOrderStatus.inPrep : existing.order.status;
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: nextStatus,
        clientName: request.clientName.trim(),
        clientContactName: request.clientContactName,
        clientPhone: request.clientPhone,
        fulfillmentType: request.fulfillmentType,
        deliveryAddress: request.fulfillmentType == FulfillmentType.delivery
            ? request.deliveryAddress?.trim()
            : request.deliveryAddress,
        handoffAtUtc: request.handoffAtUtc.toUtc(),
        handoffLocalDate: _formatUtcDate(request.handoffAtUtc),
        coldReadyTargetAtUtc: request.coldReadyTargetAtUtc?.toUtc() ??
            defaultTargets.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: request.hotReadyTargetAtUtc?.toUtc() ??
            defaultTargets.hotReadyTargetAtUtc,
        coldReadyAtUtc: existing.order.coldReadyAtUtc,
        coldReadyByStaffId: existing.order.coldReadyByStaffId,
        coldReadyByStationId: existing.order.coldReadyByStationId,
        coldEtaAtUtc: existing.order.coldEtaAtUtc,
        coldDelayReason: existing.order.coldDelayReason,
        hotReadyAtUtc: existing.order.hotReadyAtUtc,
        hotReadyByStaffId: existing.order.hotReadyByStaffId,
        hotReadyByStationId: existing.order.hotReadyByStationId,
        hotEtaAtUtc: existing.order.hotEtaAtUtc,
        hotDelayReason: existing.order.hotDelayReason,
        openVarianceCount: existing.order.openVarianceCount,
        externalInvoiceRef: request.externalInvoiceRef,
        invoicePdfMediaId: request.invoicePdfMediaId,
        invoicePdfDownloadUrl: request.invoicePdfMediaId == null
            ? null
            : mediaContentPath(request.invoicePdfMediaId!),
        dietaryTags: request.dietaryTags,
        specialInstructions: request.specialInstructions,
        lineCount: lines.length,
        packItemCount: nextPackItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: List<CateringOrderLine>.unmodifiable(lines),
      packItems: nextPackItems,
      variances: existing.variances,
    );
    _cateringOrdersById[orderId] = updated;
    if (existing.order.status != CateringOrderStatus.draft) {
      final payload = <String, Object?>{
        'orderId': updated.order.id,
        'orderNumber': updated.order.orderNumber,
        'clientName': updated.order.clientName,
        'status': updated.order.status.wireValue,
      };
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.orderMidFlightEdited,
        payload: payload,
      );
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.orderMidFlightEdited,
        payload: payload,
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertOrderMidFlightEdited,
        payload: payload,
      );
    }
    return updated;
  }

  @override
  Future<CateringOrderDetail> addAdHocPackItem({
    required String token,
    required String orderId,
    required CreateAdHocPackItemRequest request,
    String? actingStaffToken,
  }) async {
    _authorizeCateringOrderRead(token);
    final validationError = validateCreateAdHocPackItemRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final newItem = PackItem(
      id: 'pack-item-${++_cateringOrderSequence}',
      sortOrder: existing.packItems.length,
      componentName: request.componentName.trim(),
      zone: request.zone,
      prepHorizon: request.prepHorizon,
      quantity: request.quantity,
      unitLabel: request.unitLabel.trim(),
      labelTemplate: request.labelTemplate,
      packNotes: request.packNotes,
      dietaryTags: request.dietaryTags,
      status: PackItemStatus.pending,
      isAdHoc: true,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
    );
    final nextItems = <PackItem>[...existing.packItems, newItem];
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: existing.order.status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: List<PackItem>.unmodifiable(nextItems),
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> removeAdHocPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
  }) async {
    _authorizeCateringOrderRead(token);
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = existing.packItems
        .where((item) => item.id != packItemId)
        .toList(growable: false);
    final updated = CateringOrderDetail(
      order: CateringOrderSummary(
        id: existing.order.id,
        orderNumber: existing.order.orderNumber,
        status: existing.order.status,
        clientName: existing.order.clientName,
        clientContactName: existing.order.clientContactName,
        clientPhone: existing.order.clientPhone,
        fulfillmentType: existing.order.fulfillmentType,
        deliveryAddress: existing.order.deliveryAddress,
        handoffAtUtc: existing.order.handoffAtUtc,
        coldReadyTargetAtUtc: existing.order.coldReadyTargetAtUtc,
        hotReadyTargetAtUtc: existing.order.hotReadyTargetAtUtc,
        externalInvoiceRef: existing.order.externalInvoiceRef,
        invoicePdfMediaId: existing.order.invoicePdfMediaId,
        invoicePdfDownloadUrl: existing.order.invoicePdfDownloadUrl,
        dietaryTags: existing.order.dietaryTags,
        specialInstructions: existing.order.specialInstructions,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        createdAtUtc: existing.order.createdAtUtc,
        updatedAtUtc: nowUtc,
      ),
      lines: existing.lines,
      packItems: nextItems,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> acknowledgeRemovedPackItem({
    required String token,
    required String orderId,
    required String packItemId,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    _authorizeCateringOrderRead(token);
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = existing.packItems.map((item) {
      if (item.id != packItemId) return item;
      return PackItem(
        id: item.id,
        sortOrder: item.sortOrder,
        sourceKey: item.sourceKey,
        componentName: item.componentName,
        zone: item.zone,
        prepHorizon: item.prepHorizon,
        quantity: item.quantity,
        unitLabel: item.unitLabel,
        labelTemplate: item.labelTemplate,
        packNotes: item.packNotes,
        dietaryTags: item.dietaryTags,
        lineSpecialInstructions: item.lineSpecialInstructions,
        status: item.status,
        isAdHoc: item.isAdHoc,
        previousQuantity: item.previousQuantity,
        deltaQuantity: item.deltaQuantity,
        previousSummary: item.previousSummary,
        isMidFlightAddition: item.isMidFlightAddition,
        removedAcknowledged: true,
        removedAcknowledgedAtUtc: nowUtc,
        createdAtUtc: item.createdAtUtc,
        updatedAtUtc: nowUtc,
      );
    }).toList(growable: false);
    final updated = CateringOrderDetail(
      order: existing.order,
      lines: existing.lines,
      packItems: nextItems,
      variances: existing.variances,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  @override
  Future<CateringOrderDetail> updateKitchenReadiness({
    required String token,
    required String orderId,
    required UpdateKitchenReadinessRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final validationError = validateUpdateKitchenReadinessRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    String actingStaffId;
    String? stationId;
    StaffMemberProfile actingProfile;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      if (actingStaffToken == null || actingStaffToken.trim().isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'Station mutations require verified Staff Member PIN '
                'attribution.',
          ),
        );
      }
      final actingRecord = _actingTokens[actingStaffToken];
      if (actingRecord == null || actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token is invalid for this Station.',
          ),
        );
      }
      final account = _accountsById[actingRecord.staffMemberId]!;
      actingStaffId = account.profile.id;
      stationId = station.id;
      actingProfile = account.profile;
    } else {
      final record = _accessTokens[token];
      final account =
          record == null ? null : _accountsById[record.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid or expired access token.',
          ),
        );
      }
      actingStaffId = account.profile.id;
      actingProfile = account.profile;
    }

    if (!actingProfile.hasAnyRole(
      const <StaffRole>{StaffRole.admin, StaffRole.manager, StaffRole.cook},
    )) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only Cook, Manager, or Admin Staff Members may update '
              'Kitchen readiness.',
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }

    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Kitchen readiness can only be updated on scheduled or '
              'in_prep Catering Orders.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final shouldTransitionToInPrep =
        existing.order.status == CateringOrderStatus.scheduled &&
            (request.action == KitchenReadinessAction.markReady ||
                request.action == KitchenReadinessAction.delayEta);
    final nextStatus = shouldTransitionToInPrep
        ? CateringOrderStatus.inPrep
        : existing.order.status;
    final trimmedReason = request.delayReason?.trim();
    final normalizedReason =
        trimmedReason == null || trimmedReason.isEmpty ? null : trimmedReason;

    var coldReadyAt = existing.order.coldReadyAtUtc;
    var coldReadyByStaffId = existing.order.coldReadyByStaffId;
    var coldReadyByStationId = existing.order.coldReadyByStationId;
    var coldEtaAt = existing.order.coldEtaAtUtc;
    var coldDelayReason = existing.order.coldDelayReason;
    var hotReadyAt = existing.order.hotReadyAtUtc;
    var hotReadyByStaffId = existing.order.hotReadyByStaffId;
    var hotReadyByStationId = existing.order.hotReadyByStationId;
    var hotEtaAt = existing.order.hotEtaAtUtc;
    var hotDelayReason = existing.order.hotDelayReason;

    if (request.zone == KitchenReadinessZone.cold) {
      switch (request.action) {
        case KitchenReadinessAction.markReady:
          coldReadyAt = nowUtc;
          coldReadyByStaffId = actingStaffId;
          coldReadyByStationId = stationId;
          coldEtaAt = null;
          coldDelayReason = null;
        case KitchenReadinessAction.undoReady:
          coldReadyAt = null;
          coldReadyByStaffId = null;
          coldReadyByStationId = null;
        case KitchenReadinessAction.delayEta:
          coldReadyAt = null;
          coldReadyByStaffId = null;
          coldReadyByStationId = null;
          coldEtaAt = request.etaAtUtc!.toUtc();
          coldDelayReason = normalizedReason;
      }
    } else {
      switch (request.action) {
        case KitchenReadinessAction.markReady:
          hotReadyAt = nowUtc;
          hotReadyByStaffId = actingStaffId;
          hotReadyByStationId = stationId;
          hotEtaAt = null;
          hotDelayReason = null;
        case KitchenReadinessAction.undoReady:
          hotReadyAt = null;
          hotReadyByStaffId = null;
          hotReadyByStationId = null;
        case KitchenReadinessAction.delayEta:
          hotReadyAt = null;
          hotReadyByStaffId = null;
          hotReadyByStationId = null;
          hotEtaAt = request.etaAtUtc!.toUtc();
          hotDelayReason = normalizedReason;
      }
    }

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        coldReadyAtUtc: coldReadyAt,
        coldReadyByStaffId: coldReadyByStaffId,
        coldReadyByStationId: coldReadyByStationId,
        coldEtaAtUtc: coldEtaAt,
        coldDelayReason: coldDelayReason,
        hotReadyAtUtc: hotReadyAt,
        hotReadyByStaffId: hotReadyByStaffId,
        hotReadyByStationId: hotReadyByStationId,
        hotEtaAtUtc: hotEtaAt,
        hotDelayReason: hotDelayReason,
        lineCount: existing.lines.length,
        packItemCount: existing.packItems.length,
        updatedAtUtc: nowUtc,
      ),
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': updated.order.id,
      'orderNumber': updated.order.orderNumber,
      'clientName': updated.order.clientName,
      'status': updated.order.status.wireValue,
      'zone': request.zone.wireValue,
      'action': request.action.wireValue,
      'actorStaffMemberId': actingStaffId,
      if (stationId != null) 'stationId': stationId,
      if (request.etaAtUtc != null)
        'etaAtUtc': request.etaAtUtc!.toUtc().toIso8601String(),
      if (normalizedReason != null) 'delayReason': normalizedReason,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.orderKitchenReadinessUpdated,
      payload: payload,
    );
    if (request.action == KitchenReadinessAction.delayEta) {
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertKitchenDelayEta,
        payload: payload,
      );
    }

    return updated;
  }

  ({StaffMemberProfile profile, String? stationId}) _authorizePackagingActor({
    required String token,
    String? actingStaffToken,
  }) {
    StaffMemberProfile profile;
    String? stationId;
    if (token.startsWith(stationDeviceTokenPrefix)) {
      final station = _requireStationDeviceToken(token);
      if (actingStaffToken == null || actingStaffToken.trim().isEmpty) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffRequired,
            message: 'Station mutations require verified Staff Member PIN '
                'attribution.',
          ),
        );
      }
      final actingRecord = _actingTokens[actingStaffToken];
      if (actingRecord == null || actingRecord.stationId != station.id) {
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.actingStaffStationMismatch,
            message: 'Acting Staff Member token is invalid for this Station.',
          ),
        );
      }
      profile = _accountsById[actingRecord.staffMemberId]!.profile;
      stationId = station.id;
    } else {
      final record = _accessTokens[token];
      final account =
          record == null ? null : _accountsById[record.staffMemberId];
      if (account == null || !account.profile.isActive) {
        throw const ApiException(
          statusCode: 401,
          error: ApiError(
            code: ApiErrorCodes.unauthenticated,
            message: 'Invalid or expired access token.',
          ),
        );
      }
      profile = account.profile;
    }

    if (!profile.hasAnyRole(
      const <StaffRole>{
        StaffRole.admin,
        StaffRole.manager,
        StaffRole.packager,
      },
    )) {
      throw const ApiException(
        statusCode: 403,
        error: ApiError(
          code: ApiErrorCodes.forbidden,
          message: 'Only Packager, Manager, or Admin Staff Members may '
              'perform Packaging actions.',
        ),
      );
    }
    return (profile: profile, stationId: stationId);
  }

  @override
  Future<CateringOrderDetail> resolvePackItem({
    required String token,
    required String orderId,
    required String packItemId,
    required ResolvePackItemRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final validationError = validateResolvePackItemRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Pack Items can only be resolved on scheduled or in_prep '
              'Catering Orders.',
        ),
      );
    }

    final targetIndex =
        existing.packItems.indexWhere((item) => item.id == packItemId);
    if (targetIndex < 0) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Pack Item not found.',
        ),
      );
    }
    final targetItem = existing.packItems[targetIndex];
    if (targetItem.status == PackItemStatus.removed) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Removed Pack Items must be acknowledged rather than '
              'packed.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final nextItems = List<PackItem>.of(existing.packItems);
    nextItems[targetIndex] = PackItem(
      id: targetItem.id,
      sortOrder: targetItem.sortOrder,
      sourceKey: targetItem.sourceKey,
      componentName: targetItem.componentName,
      zone: targetItem.zone,
      prepHorizon: targetItem.prepHorizon,
      quantity: targetItem.quantity,
      unitLabel: targetItem.unitLabel,
      labelTemplate: targetItem.labelTemplate,
      packNotes: targetItem.packNotes,
      dietaryTags: targetItem.dietaryTags,
      lineSpecialInstructions: targetItem.lineSpecialInstructions,
      status: request.status,
      isAdHoc: targetItem.isAdHoc,
      updatedByStaffId: actor.profile.id,
      updatedByStationId: actor.stationId,
      createdAtUtc: targetItem.createdAtUtc,
      updatedAtUtc: nowUtc,
    );

    final nextVariances = List<CateringVariance>.of(existing.variances);
    CateringVariance? createdVariance;
    if (request.status == PackItemStatus.packed) {
      for (var i = 0; i < nextVariances.length; i++) {
        final v = nextVariances[i];
        if (v.packItemId == packItemId &&
            (v.status == VarianceStatus.open ||
                v.status == VarianceStatus.acknowledged)) {
          nextVariances[i] = CateringVariance(
            id: v.id,
            cateringOrderId: v.cateringOrderId,
            packItemId: v.packItemId,
            packItemComponentName: v.packItemComponentName,
            varianceType: v.varianceType,
            reason: v.reason,
            substitutionNote: v.substitutionNote,
            staffMemberId: v.staffMemberId,
            staffMemberName: v.staffMemberName,
            stationId: v.stationId,
            status: VarianceStatus.resolved,
            resolvedByStaffId: actor.profile.id,
            resolvedByStaffName: actor.profile.displayName,
            resolvedAtUtc: nowUtc,
            resolutionNote:
                'Auto-closed when Pack Item was re-resolved to packed.',
            createdAtUtc: v.createdAtUtc,
            updatedAtUtc: nowUtc,
          );
        }
      }
    } else {
      for (var i = 0; i < nextVariances.length; i++) {
        final v = nextVariances[i];
        if (v.packItemId == packItemId &&
            (v.status == VarianceStatus.open ||
                v.status == VarianceStatus.acknowledged)) {
          nextVariances[i] = CateringVariance(
            id: v.id,
            cateringOrderId: v.cateringOrderId,
            packItemId: v.packItemId,
            packItemComponentName: v.packItemComponentName,
            varianceType: v.varianceType,
            reason: v.reason,
            substitutionNote: v.substitutionNote,
            staffMemberId: v.staffMemberId,
            staffMemberName: v.staffMemberName,
            stationId: v.stationId,
            status: VarianceStatus.resolved,
            resolvedByStaffId: actor.profile.id,
            resolvedByStaffName: actor.profile.displayName,
            resolvedAtUtc: nowUtc,
            resolutionNote: 'Superseded by updated Pack Item resolution.',
            createdAtUtc: v.createdAtUtc,
            updatedAtUtc: nowUtc,
          );
        }
      }
      createdVariance = CateringVariance(
        id: 'variance-${++_tokenSequence}',
        cateringOrderId: orderId,
        packItemId: packItemId,
        packItemComponentName: targetItem.componentName,
        varianceType: VarianceType.fromPackItemStatus(request.status)!,
        reason: request.reason!.trim(),
        substitutionNote: _trimOrNull(request.substitutionNote),
        staffMemberId: actor.profile.id,
        staffMemberName: actor.profile.displayName,
        stationId: actor.stationId,
        status: VarianceStatus.open,
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );
      nextVariances.add(createdVariance);
    }

    final nextStatus = existing.order.status == CateringOrderStatus.scheduled
        ? CateringOrderStatus.inPrep
        : existing.order.status;
    final openVarianceCount =
        nextVariances.where((v) => v.status == VarianceStatus.open).length;

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        openVarianceCount: openVarianceCount,
        lineCount: existing.lines.length,
        packItemCount: nextItems.length,
        updatedAtUtc: nowUtc,
      ),
      packItems: nextItems,
      variances: nextVariances,
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': orderId,
      'packItemId': packItemId,
      'status': request.status.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.packItemUpdated,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.packItemUpdated,
      payload: payload,
    );
    if (createdVariance != null) {
      final vPayload = <String, Object?>{
        'orderId': orderId,
        'varianceId': createdVariance.id,
        'packItemId': packItemId,
        'varianceType': createdVariance.varianceType.wireValue,
        'reason': createdVariance.reason,
      };
      broadcastTopicEvent(
        topic: EventTopic.packaging,
        eventType: RealtimeEventTypes.varianceCreated,
        payload: vPayload,
      );
      broadcastTopicEvent(
        topic: EventTopic.orders,
        eventType: RealtimeEventTypes.varianceCreated,
        payload: vPayload,
      );
      broadcastTopicEvent(
        topic: EventTopic.alerts,
        eventType: RealtimeEventTypes.alertVarianceCreated,
        payload: vPayload,
      );
    }

    return updated;
  }

  @override
  Future<List<CateringVariance>> listOrderVariances({
    required String accessToken,
    required String orderId,
  }) async {
    _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    return List<CateringVariance>.unmodifiable(existing.variances);
  }

  @override
  Future<CateringVariance> updateOrderVariance({
    required String accessToken,
    required String orderId,
    required String varianceId,
    required UpdateVarianceRequest request,
  }) async {
    final account = _requireIndividualRoleAccessToken(
      accessToken,
      const <StaffRole>{StaffRole.admin, StaffRole.manager},
    );
    final validationError = validateUpdateVarianceRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    final idx = existing.variances.indexWhere((v) => v.id == varianceId);
    if (idx < 0) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Variance not found.',
        ),
      );
    }
    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final v = existing.variances[idx];
    final updatedVariance = CateringVariance(
      id: v.id,
      cateringOrderId: v.cateringOrderId,
      packItemId: v.packItemId,
      handoffId: v.handoffId,
      packItemComponentName: v.packItemComponentName,
      varianceType: v.varianceType,
      reason: v.reason,
      substitutionNote: v.substitutionNote,
      staffMemberId: v.staffMemberId,
      staffMemberName: v.staffMemberName,
      stationId: v.stationId,
      status: request.status,
      resolvedByStaffId: account.profile.id,
      resolvedByStaffName: account.profile.displayName,
      resolvedAtUtc: request.status == VarianceStatus.resolved ? nowUtc : null,
      resolutionNote: _trimOrNull(request.resolutionNote),
      createdAtUtc: v.createdAtUtc,
      updatedAtUtc: nowUtc,
    );
    final nextVariances = List<CateringVariance>.of(existing.variances);
    nextVariances[idx] = updatedVariance;
    final openVarianceCount = nextVariances
        .where((item) => item.status == VarianceStatus.open)
        .length;
    _cateringOrdersById[orderId] = existing.copyWith(
      order: existing.order.copyWith(
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        openVarianceCount: openVarianceCount,
        updatedAtUtc: nowUtc,
      ),
      variances: nextVariances,
    );

    final payload = <String, Object?>{
      'orderId': orderId,
      'varianceId': varianceId,
      'status': request.status.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.varianceResolved,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.varianceResolved,
      payload: payload,
    );
    return updatedVariance;
  }

  @override
  Future<CateringOrderDetail> markOrderPacked({
    required String token,
    required String orderId,
    required MarkOrderPackedRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final validationError = validateMarkOrderPackedRequest(request);
    if (validationError != null) {
      throw ApiException(
        statusCode: 400,
        error: ApiError(
          code: validationError.code,
          message: validationError.message,
        ),
      );
    }

    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.scheduled &&
        existing.order.status != CateringOrderStatus.inPrep) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.orderNotEditable,
          message: 'Only scheduled or in_prep Catering Orders can be marked '
              'packed.',
        ),
      );
    }

    final unresolvedCount = existing.packItems
        .where(
          (item) =>
              item.status == PackItemStatus.pending ||
              item.status == PackItemStatus.needsUpdate,
        )
        .length;
    if (unresolvedCount > 0) {
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.packItemsUnresolved,
          message: 'Cannot mark Catering Order as packed while '
              '$unresolvedCount Pack Item(s) remain pending or need update.',
        ),
      );
    }
    final unackedCount = existing.packItems
        .where(
          (item) =>
              item.status == PackItemStatus.removed &&
              !item.removedAcknowledged,
        )
        .length;
    if (unackedCount > 0) {
      throw ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.removedItemsUnacknowledged,
          message: 'Cannot mark Catering Order as packed while $unackedCount '
              'removed Pack Item(s) remain unacknowledged.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: CateringOrderStatus.packed,
        handoffLocalDate: existing.order.handoffLocalDate ??
            _formatUtcDate(existing.order.handoffAtUtc),
        packedAtUtc: nowUtc,
        packedByStaffId: actor.profile.id,
        packedStationId: actor.stationId,
        packedContainerCount: request.containerCount,
        packedHotContainers: request.hotContainers,
        packedColdContainers: request.coldContainers,
        packedDryContainers: request.dryContainers,
        updatedAtUtc: nowUtc,
      ),
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'orderId': orderId,
      'orderNumber': updated.order.orderNumber,
      'packedContainerCount': request.containerCount,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.orderPacked,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.orderPacked,
      payload: payload,
    );
    return updated;
  }

  @override
  Future<CateringOrderDetail> recordClientPickup({
    required String token,
    required String orderId,
    required RecordClientPickupRequest request,
    String? actingStaffToken,
    String? idempotencyKey,
  }) async {
    _recordIdempotencyKey(idempotencyKey);
    final actor = _authorizePackagingActor(
      token: token,
      actingStaffToken: actingStaffToken,
    );
    final existing = _cateringOrdersById[orderId];
    if (existing == null) {
      throw const ApiException(
        statusCode: 404,
        error: ApiError(
          code: ApiErrorCodes.notFound,
          message: 'Catering Order not found.',
        ),
      );
    }
    if (existing.order.fulfillmentType != FulfillmentType.pickup) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Client Picked Up Handoff is only allowed for pickup '
              'Catering Orders.',
        ),
      );
    }
    if (existing.order.status != CateringOrderStatus.packed) {
      throw const ApiException(
        statusCode: 409,
        error: ApiError(
          code: ApiErrorCodes.conflict,
          message: 'Only packed Catering Orders can be marked Picked Up.',
        ),
      );
    }

    final nowUtc = fakeNowUtc.add(Duration(minutes: ++_tokenSequence));
    final containerCount = existing.order.packedContainerCount ?? 1;
    final trimmedRecipient = request.recipientName?.trim();
    final trimmedNote = request.note?.trim();
    final handoff = Handoff(
      id: 'handoff-${++_tokenSequence}',
      cateringOrderId: orderId,
      handoffType: HandoffType.clientPickup,
      expectedContainerCount: containerCount,
      actualContainerCount: containerCount,
      recipientName: (trimmedRecipient == null || trimmedRecipient.isEmpty)
          ? null
          : trimmedRecipient,
      note: (trimmedNote == null || trimmedNote.isEmpty) ? null : trimmedNote,
      staffMemberId: actor.profile.id,
      staffMemberName: actor.profile.displayName,
      stationId: actor.stationId,
      occurredAtUtc: nowUtc,
    );

    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: CateringOrderStatus.pickedUp,
        updatedAtUtc: nowUtc,
      ),
      handoffs: <Handoff>[...existing.handoffs, handoff],
    );
    _cateringOrdersById[orderId] = updated;

    final payload = <String, Object?>{
      'handoffId': handoff.id,
      'orderId': orderId,
      'orderNumber': updated.order.orderNumber,
      'status': CateringOrderStatus.pickedUp.wireValue,
      'handoffType': HandoffType.clientPickup.wireValue,
    };
    broadcastTopicEvent(
      topic: EventTopic.orders,
      eventType: RealtimeEventTypes.handoffRecorded,
      payload: payload,
    );
    broadcastTopicEvent(
      topic: EventTopic.packaging,
      eventType: RealtimeEventTypes.handoffRecorded,
      payload: payload,
    );
    return updated;
  }

  /// Seeds a Handoff (and optional linked Handoff Variance) on an existing
  /// Catering Order in the in-memory fake for Seam 2 Manager Orders tests.
  CateringOrderDetail seedOrderHandoff({
    required String orderId,
    required Handoff handoff,
    CateringVariance? handoffVariance,
    CateringOrderStatus? nextStatus,
  }) {
    final existing = _cateringOrdersById[orderId]!;
    final nextVariances = handoffVariance == null
        ? existing.variances
        : <CateringVariance>[...existing.variances, handoffVariance];
    final openVarianceCount =
        nextVariances.where((v) => v.status == VarianceStatus.open).length;
    final updated = existing.copyWith(
      order: existing.order.copyWith(
        status: nextStatus ?? existing.order.status,
        openVarianceCount: openVarianceCount,
      ),
      handoffs: <Handoff>[...existing.handoffs, handoff],
      variances: nextVariances,
    );
    _cateringOrdersById[orderId] = updated;
    return updated;
  }

  bool _authorizeCateringOrderRead(String token) {
    final record = _accessTokens[token];
    if (record != null) {
      final account = _accountsById[record.staffMemberId];
      if (account != null && account.profile.isActive) {
        if (account.profile.hasAnyRole(
          const <StaffRole>{StaffRole.admin, StaffRole.manager},
        )) {
          return true;
        }
        if (account.profile.hasAnyRole(
          const <StaffRole>{StaffRole.cook, StaffRole.packager},
        )) {
          return false;
        }
        throw const ApiException(
          statusCode: 403,
          error: ApiError(
            code: ApiErrorCodes.forbidden,
            message: 'You do not have permission to access Catering Orders.',
          ),
        );
      }
    }
    _requireStationDeviceToken(token);
    return false;
  }

  String _formatUtcDate(DateTime dt) {
    final u = dt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Seeds a bistro **Vehicle** directly into the in-memory store for Seam 2
}
