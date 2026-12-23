import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:test/test.dart';

void main() {
  group('Catering Order contracts', () {
    test('path helpers encode order IDs cleanly', () {
      expect(cateringOrdersPath, '/api/v1/catering/orders');
      expect(
        cateringOrderPath('order 1/2'),
        '/api/v1/catering/orders/order%201%2F2',
      );
      expect(
        cateringOrderPublishPath('abc-123'),
        '/api/v1/catering/orders/abc-123/publish',
      );
      expect(
        cateringOrderCancelPath('abc-123'),
        '/api/v1/catering/orders/abc-123/cancel',
      );
    });

    test('CateringOrderStatus parses all Sprint 2 and Sprint 3 wire values',
        () {
      expect(
        CateringOrderStatus.values.map((s) => s.wireValue),
        <String>[
          'draft',
          'scheduled',
          'in_prep',
          'packed',
          'loaded',
          'delivered',
          'picked_up',
          'cancelled',
        ],
      );
      for (final status in CateringOrderStatus.values) {
        expect(
          CateringOrderStatus.fromWireValue(status.wireValue.toUpperCase()),
          status,
        );
      }
      expect(CateringOrderStatus.tryFromWireValue('unknown'), isNull);
    });

    test(
        'FulfillmentType, PackItemStatus, and CateringOrderDateWindow round '
        'trip wire values', () {
      for (final type in FulfillmentType.values) {
        expect(FulfillmentType.fromWireValue(type.wireValue), type);
      }
      expect(FulfillmentType.tryFromWireValue('drone'), isNull);

      for (final status in PackItemStatus.values) {
        expect(PackItemStatus.fromWireValue(status.wireValue), status);
      }
      expect(PackItemStatus.tryFromWireValue('missing'), isNull);

      for (final window in CateringOrderDateWindow.values) {
        expect(
          CateringOrderDateWindow.fromWireValue(window.wireValue),
          window,
        );
      }
      expect(CateringOrderDateWindow.tryFromWireValue('next_year'), isNull);
    });

    test(
        'computeDefaultReadyTargets uses bistro defaults and max line '
        'overrides', () {
      final handoff = DateTime.utc(2026, 12, 18, 17, 30);

      // No Menu Item overrides -> uses bistro defaults (60m cold, 30m hot).
      final defaultTargets = computeDefaultReadyTargets(
        handoffAtUtc: handoff,
        bistroDefaultColdLeadMinutes: 60,
        bistroDefaultHotLeadMinutes: 30,
        lineLeadTimes: const <({
          int? defaultColdLeadMinutes,
          int? defaultHotLeadMinutes,
        })>[
          (defaultColdLeadMinutes: null, defaultHotLeadMinutes: null),
        ],
      );
      expect(
        defaultTargets.coldReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 16, 30),
      );
      expect(
        defaultTargets.hotReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 17),
      );

      // Multiple lines: picks the maximum applicable lead time across lines.
      final maxOverrideTargets = computeDefaultReadyTargets(
        handoffAtUtc: handoff,
        bistroDefaultColdLeadMinutes: 60,
        bistroDefaultHotLeadMinutes: 30,
        lineLeadTimes: const <({
          int? defaultColdLeadMinutes,
          int? defaultHotLeadMinutes,
        })>[
          (defaultColdLeadMinutes: 90, defaultHotLeadMinutes: 20),
          (defaultColdLeadMinutes: 45, defaultHotLeadMinutes: null),
        ],
      );
      // Cold: max(90, 45) = 90 min -> 16:00 UTC.
      // Hot: max(20, bistro default 30) = 30 min -> 17:00 UTC.
      expect(
        maxOverrideTargets.coldReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 16),
      );
      expect(
        maxOverrideTargets.hotReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 17),
      );

      // All lines override with smaller lead time -> honors line override.
      final shorterOverrideTargets = computeDefaultReadyTargets(
        handoffAtUtc: handoff,
        bistroDefaultColdLeadMinutes: 60,
        bistroDefaultHotLeadMinutes: 30,
        lineLeadTimes: const <({
          int? defaultColdLeadMinutes,
          int? defaultHotLeadMinutes,
        })>[
          (defaultColdLeadMinutes: 45, defaultHotLeadMinutes: 20),
        ],
      );
      expect(
        shorterOverrideTargets.coldReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 16, 45),
      );
      expect(
        shorterOverrideTargets.hotReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 17, 10),
      );
    });

    test(
        'validateCreateCateringOrderRequest enforces client, delivery '
        'address, lines, and initial status', () {
      final validRequest = CreateCateringOrderRequest(
        clientName: 'Red River Health Centre',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '123 Portage Ave, Winnipeg, MB',
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        lines: const <CateringOrderLineInput>[
          CateringOrderLineInput(
            menuItemId: '11111111-1111-4111-8111-111111111111',
            quantity: 25,
          ),
        ],
      );
      expect(validateCreateCateringOrderRequest(validRequest), isNull);

      final missingAddress = CreateCateringOrderRequest(
        clientName: 'Red River Health Centre',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '   ',
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        lines: validRequest.lines,
      );
      final addressErr = validateCreateCateringOrderRequest(missingAddress);
      expect(addressErr, isNotNull);
      expect(addressErr!.code, ApiErrorCodes.deliveryAddressRequired);

      final pickupWithoutAddress = CreateCateringOrderRequest(
        clientName: 'Red River Health Centre',
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        lines: validRequest.lines,
      );
      expect(validateCreateCateringOrderRequest(pickupWithoutAddress), isNull);

      final invalidInitialStatus = CreateCateringOrderRequest(
        clientName: 'Red River Health Centre',
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        status: CateringOrderStatus.packed,
        lines: validRequest.lines,
      );
      final statusErr =
          validateCreateCateringOrderRequest(invalidInitialStatus);
      expect(statusErr, isNotNull);
      expect(statusErr!.code, ApiErrorCodes.validationError);

      final emptyLines = CreateCateringOrderRequest(
        clientName: 'Red River Health Centre',
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        lines: const <CateringOrderLineInput>[],
      );
      expect(
        validateCreateCateringOrderRequest(emptyLines)?.code,
        ApiErrorCodes.validationError,
      );
    });

    test(
        'CreateCateringOrderRequest, CateringOrderDetail, and '
        'CateringOrderListResponse round-trip JSON cleanly', () {
      final createRequest = CreateCateringOrderRequest(
        clientName: 'Assembly of Manitoba Chiefs',
        clientContactName: 'Morgan Sinclair',
        clientPhone: '204-555-0199',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '200-275 Portage Ave, Winnipeg, MB',
        handoffAtUtc: DateTime.utc(2026, 12, 19, 17, 30),
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 19, 16, 15),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 19, 17),
        externalInvoiceRef: 'INV-2026-4410',
        invoicePdfMediaId: '22222222-2222-4222-8222-222222222222',
        dietaryTags: const <String>['Nut-Free', 'Gluten-Free'],
        specialInstructions: 'Call reception upon arrival.',
        status: CateringOrderStatus.draft,
        lines: const <CateringOrderLineInput>[
          CateringOrderLineInput(
            menuItemId: '11111111-1111-4111-8111-111111111111',
            quantity: 25,
            dietaryTags: <String>['Gluten-Free'],
            specialInstructions: 'Pack sauce separately',
          ),
        ],
      );
      expect(
        CreateCateringOrderRequest.fromJson(createRequest.toJson()),
        createRequest,
      );

      const cancelRequest =
          CancelCateringOrderRequest(reason: 'Client rescheduled event.');
      expect(
        CancelCateringOrderRequest.fromJson(cancelRequest.toJson()),
        cancelRequest,
      );

      final summary = CateringOrderSummary(
        id: '33333333-3333-4333-8333-333333333333',
        orderNumber: 'CO-1001',
        status: CateringOrderStatus.scheduled,
        clientName: 'Assembly of Manitoba Chiefs',
        clientContactName: 'Morgan Sinclair',
        clientPhone: '204-555-0199',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '200-275 Portage Ave, Winnipeg, MB',
        handoffAtUtc: DateTime.utc(2026, 12, 19, 17, 30),
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 19, 16, 15),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 19, 17),
        externalInvoiceRef: 'INV-2026-4410',
        invoicePdfMediaId: '22222222-2222-4222-8222-222222222222',
        invoicePdfDownloadUrl:
            '/api/v1/media/22222222-2222-4222-8222-222222222222/content',
        dietaryTags: const <String>['Gluten-Free', 'Nut-Free'],
        specialInstructions: 'Call reception upon arrival.',
        lineCount: 1,
        packItemCount: 2,
        createdAtUtc: DateTime.utc(2026, 12, 17, 14),
        updatedAtUtc: DateTime.utc(2026, 12, 17, 14),
      );

      final listResponse = CateringOrderListResponse(
        bistroTimezone: 'America/Winnipeg',
        bistroLocalDate: '2026-12-17',
        defaultColdLeadMinutes: 60,
        defaultHotLeadMinutes: 30,
        orders: <CateringOrderSummary>[summary],
      );
      expect(
        CateringOrderListResponse.fromJson(listResponse.toJson()),
        listResponse,
      );

      final packItem = PackItem(
        id: '55555555-5555-4555-8555-555555555555',
        sortOrder: 0,
        sourceKey: '12:cutlery sets|dry|advance|1:g',
        componentName: 'Cutlery Sets',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantity: 450,
        unitLabel: 'g',
        labelTemplate: 'Cutlery - {qty}',
        packNotes: 'Weigh on counter scale',
        dietaryTags: const <String>['Gluten-Free'],
        lineSpecialInstructions: 'Pack sauce separately',
        status: PackItemStatus.pending,
        isAdHoc: false,
        createdAtUtc: DateTime.utc(2026, 12, 17, 14),
        updatedAtUtc: DateTime.utc(2026, 12, 17, 14),
      );
      expect(packItem.formattedQuantity, '450g');

      final detail = CateringOrderDetail(
        order: summary,
        lines: const <CateringOrderLine>[
          CateringOrderLine(
            id: '44444444-4444-4444-8444-444444444444',
            sortOrder: 0,
            menuItemId: '11111111-1111-4111-8111-111111111111',
            menuItemName: 'Bannock Taco Bar',
            quantity: 25,
            dietaryTags: <String>['Gluten-Free'],
            specialInstructions: 'Pack sauce separately',
          ),
        ],
        packItems: <PackItem>[packItem],
      );
      expect(
        CateringOrderDetail.fromJson(detail.toJson()),
        detail,
      );
    });

    test(
        'mid-flight update, ad-hoc pack item, and diff/removal path helpers '
        'round-trip cleanly', () {
      expect(
        cateringOrderPackItemsPath('order-1'),
        '/api/v1/catering/orders/order-1/pack_items',
      );
      expect(
        cateringOrderPackItemPath('order-1', 'item 2'),
        '/api/v1/catering/orders/order-1/pack_items/item%202',
      );
      expect(
        cateringOrderPackItemAcknowledgeRemovalPath('order-1', 'item-2'),
        '/api/v1/catering/orders/order-1/pack_items/item-2/acknowledge_removal',
      );

      final updateReq = UpdateCateringOrderRequest(
        clientName: 'Red River College',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '2055 Notre Dame Ave',
        handoffAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
        confirmReopenPacked: true,
        lines: const <CateringOrderLineInput>[
          CateringOrderLineInput(menuItemId: 'menu-1', quantity: 35),
        ],
      );
      expect(validateUpdateCateringOrderRequest(updateReq), isNull);
      expect(
        UpdateCateringOrderRequest.fromJson(updateReq.toJson()),
        updateReq,
      );

      const adHocReq = CreateAdHocPackItemRequest(
        componentName: 'Extra Napkins',
        quantity: 2,
        unitLabel: 'packs',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        dietaryTags: <String>['Nut-Free'],
        packNotes: 'Include cocktail napkins',
      );
      expect(validateCreateAdHocPackItemRequest(adHocReq), isNull);
      expect(
        CreateAdHocPackItemRequest.fromJson(adHocReq.toJson()),
        adHocReq,
      );

      final invalidAdHoc = validateCreateAdHocPackItemRequest(
        const CreateAdHocPackItemRequest(
          componentName: ' ',
          quantity: 0,
          unitLabel: '',
          zone: PackZone.dry,
          prepHorizon: PackPrepHorizon.advance,
        ),
      );
      expect(invalidAdHoc, isNotNull);

      final diffedItem = PackItem(
        id: 'pack-diff-1',
        sortOrder: 0,
        sourceKey: 'key-1',
        componentName: 'Cutlery',
        zone: PackZone.dry,
        prepHorizon: PackPrepHorizon.advance,
        quantity: 630,
        unitLabel: 'g',
        status: PackItemStatus.needsUpdate,
        isAdHoc: false,
        previousQuantity: 450,
        deltaQuantity: 180,
        previousSummary: 'Dietary: None → Gluten-Free',
        removedAcknowledged: true,
        removedAcknowledgedAtUtc: DateTime.utc(2026, 12, 18, 13),
        removedAcknowledgedByStaffId: 'staff-1',
        removedAcknowledgedByStationId: 'station-1',
        updatedByStaffId: 'staff-2',
        updatedByStationId: 'station-2',
        createdAtUtc: DateTime.utc(2026, 12, 18, 12),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 13),
      );
      expect(
        diffedItem.formattedDeltaBadge,
        'Was 450g → Now 630g (+180g) • Dietary: None → Gluten-Free',
      );
      expect(PackItem.fromJson(diffedItem.toJson()), diffedItem);
    });

    test(
        'kitchen readiness path helper, enums, request validation, and '
        'CateringOrderSummary readiness fields round-trip cleanly', () {
      expect(
        cateringOrderKitchenReadinessPath('order 1'),
        '/api/v1/catering/orders/order%201/kitchen_readiness',
      );

      for (final zone in KitchenReadinessZone.values) {
        expect(KitchenReadinessZone.fromWireValue(zone.wireValue), zone);
      }
      expect(KitchenReadinessZone.tryFromWireValue('dry'), isNull);

      for (final action in KitchenReadinessAction.values) {
        expect(KitchenReadinessAction.fromWireValue(action.wireValue), action);
      }
      expect(KitchenReadinessAction.tryFromWireValue('unknown'), isNull);

      const markColdReady = UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.cold,
        action: KitchenReadinessAction.markReady,
      );
      expect(validateUpdateKitchenReadinessRequest(markColdReady), isNull);
      expect(
        UpdateKitchenReadinessRequest.fromJson(markColdReady.toJson()),
        markColdReady,
      );

      final delayHot = UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.hot,
        action: KitchenReadinessAction.delayEta,
        etaAtUtc: DateTime.utc(2026, 12, 18, 17, 15),
        delayReason: 'Oven batch running 15 minutes behind',
      );
      expect(validateUpdateKitchenReadinessRequest(delayHot), isNull);
      expect(
        UpdateKitchenReadinessRequest.fromJson(delayHot.toJson()),
        delayHot,
      );

      const missingEtaDelay = UpdateKitchenReadinessRequest(
        zone: KitchenReadinessZone.hot,
        action: KitchenReadinessAction.delayEta,
      );
      expect(
        validateUpdateKitchenReadinessRequest(missingEtaDelay),
        isNotNull,
      );

      final summary = CateringOrderSummary(
        id: 'order-ready-1',
        orderNumber: 'CO-1042',
        status: CateringOrderStatus.inPrep,
        clientName: 'Prairie Health',
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
        coldReadyAtUtc: DateTime.utc(2026, 12, 18, 16, 55),
        coldReadyByStaffId: 'staff-cook-1',
        coldReadyByStationId: 'station-kitchen-1',
        hotEtaAtUtc: DateTime.utc(2026, 12, 18, 17, 45),
        hotDelayReason: 'Extra bannock tray',
        lineCount: 2,
        packItemCount: 4,
        createdAtUtc: DateTime.utc(2026, 12, 18, 12),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 16, 55),
      );
      expect(summary.isColdReady, isTrue);
      expect(summary.isHotReady, isFalse);
      expect(
        summary.earliestPendingReadyTargetAtUtc,
        DateTime.utc(2026, 12, 18, 17, 30),
      );
      expect(CateringOrderSummary.fromJson(summary.toJson()), summary);
    });

    test(
        'Variance, Pack Item resolution, and Packed completion contracts '
        'validate and round-trip JSON', () {
      expect(
        cateringOrderVariancesPath('ord-1'),
        '/api/v1/catering/orders/ord-1/variances',
      );
      expect(
        cateringOrderVariancePath('ord-1', 'var-2'),
        '/api/v1/catering/orders/ord-1/variances/var-2',
      );
      expect(
        cateringOrderPackPath('ord-1'),
        '/api/v1/catering/orders/ord-1/pack',
      );

      for (final type in VarianceType.values) {
        expect(VarianceType.fromWireValue(type.wireValue), type);
      }
      expect(VarianceType.tryFromWireValue('unknown'), isNull);

      for (final status in VarianceStatus.values) {
        expect(VarianceStatus.fromWireValue(status.wireValue), status);
      }
      expect(VarianceStatus.tryFromWireValue('closed'), isNull);

      const packedReq = ResolvePackItemRequest(status: PackItemStatus.packed);
      expect(validateResolvePackItemRequest(packedReq), isNull);
      expect(
        ResolvePackItemRequest.fromJson(packedReq.toJson()),
        packedReq,
      );

      const shortedMissingReason = ResolvePackItemRequest(
        status: PackItemStatus.shorted,
        reason: '   ',
      );
      expect(
        validateResolvePackItemRequest(shortedMissingReason)?.code,
        ApiErrorCodes.varianceReasonRequired,
      );

      const substitutedReq = ResolvePackItemRequest(
        status: PackItemStatus.substituted,
        reason: 'Out of bamboo tongs',
        substitutionNote: 'Packed stainless tongs instead',
      );
      expect(validateResolvePackItemRequest(substitutedReq), isNull);
      expect(
        ResolvePackItemRequest.fromJson(substitutedReq.toJson()),
        substitutedReq,
      );

      const invalidResolveStatus = ResolvePackItemRequest(
        status: PackItemStatus.pending,
      );
      expect(
        validateResolvePackItemRequest(invalidResolveStatus)?.code,
        ApiErrorCodes.validationError,
      );

      const ackVariance = UpdateVarianceRequest(
        status: VarianceStatus.acknowledged,
        resolutionNote: 'Client notified',
      );
      expect(validateUpdateVarianceRequest(ackVariance), isNull);
      expect(
        UpdateVarianceRequest.fromJson(ackVariance.toJson()),
        ackVariance,
      );

      const invalidOpenUpdate = UpdateVarianceRequest(
        status: VarianceStatus.open,
      );
      expect(
        validateUpdateVarianceRequest(invalidOpenUpdate)?.code,
        ApiErrorCodes.validationError,
      );

      const validPacked = MarkOrderPackedRequest(
        containerCount: 4,
        hotContainers: 2,
        coldContainers: 1,
        dryContainers: 1,
      );
      expect(validateMarkOrderPackedRequest(validPacked), isNull);
      expect(
        MarkOrderPackedRequest.fromJson(validPacked.toJson()),
        validPacked,
      );

      const zeroContainers = MarkOrderPackedRequest(containerCount: 0);
      expect(
        validateMarkOrderPackedRequest(zeroContainers)?.code,
        ApiErrorCodes.invalidContainerCount,
      );

      const negativeZone = MarkOrderPackedRequest(
        containerCount: 2,
        hotContainers: -1,
      );
      expect(
        validateMarkOrderPackedRequest(negativeZone)?.code,
        ApiErrorCodes.invalidContainerCount,
      );

      final variance = CateringVariance(
        id: 'var-1',
        cateringOrderId: 'ord-1',
        packItemId: 'item-1',
        packItemComponentName: 'Serving Tongs',
        varianceType: VarianceType.shorted,
        reason: 'Only 1 pair available',
        staffMemberId: 'staff-1',
        staffMemberName: 'Jordan Packager',
        stationId: 'station-1',
        status: VarianceStatus.resolved,
        resolvedByStaffId: 'mgr-1',
        resolvedByStaffName: 'Morgan Manager',
        resolvedAtUtc: DateTime.utc(2026, 12, 18, 17, 10),
        resolutionNote: 'Confirmed with client',
        createdAtUtc: DateTime.utc(2026, 12, 18, 17),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 17, 10),
      );
      expect(CateringVariance.fromJson(variance.toJson()), variance);

      final packedSummary = CateringOrderSummary(
        id: 'ord-1',
        orderNumber: 'CO-1050',
        status: CateringOrderStatus.packed,
        clientName: 'Red River Health',
        fulfillmentType: FulfillmentType.delivery,
        deliveryAddress: '100 Main St',
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        handoffLocalDate: '2026-12-18',
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
        packedAtUtc: DateTime.utc(2026, 12, 18, 17, 40),
        packedByStaffId: 'staff-1',
        packedStationId: 'station-1',
        packedContainerCount: 4,
        packedHotContainers: 2,
        packedColdContainers: 1,
        packedDryContainers: 1,
        openVarianceCount: 1,
        lineCount: 1,
        packItemCount: 3,
        createdAtUtc: DateTime.utc(2026, 12, 18, 12),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 17, 40),
      );
      expect(
        CateringOrderSummary.fromJson(packedSummary.toJson()),
        packedSummary,
      );

      final detail = CateringOrderDetail(
        order: packedSummary,
        lines: const <CateringOrderLine>[],
        packItems: const <PackItem>[],
        variances: <CateringVariance>[variance],
      );
      expect(CateringOrderDetail.fromJson(detail.toJson()), detail);
    });

    test(
        'Handoff, unified VarianceScope (pack_item XOR handoff), and client '
        'pickup request contracts validate and round-trip JSON', () {
      expect(
        cateringOrderClientPickupPath('ord 1'),
        '/api/v1/catering/orders/ord%201/client_pickup',
      );

      for (final type in HandoffType.values) {
        expect(HandoffType.fromWireValue(type.wireValue), type);
      }
      expect(HandoffType.tryFromWireValue('unknown'), isNull);

      for (final scope in VarianceScope.values) {
        expect(VarianceScope.fromWireValue(scope.wireValue), scope);
      }
      expect(VarianceScope.tryFromWireValue('order'), isNull);

      expect(
        validateVarianceScope(packItemId: 'item-1'),
        isNull,
      );
      expect(
        validateVarianceScope(handoffId: 'handoff-1'),
        isNull,
      );
      expect(
        validateVarianceScope()?.code,
        ApiErrorCodes.validationError,
      );
      expect(
        validateVarianceScope(
          packItemId: 'item-1',
          handoffId: 'handoff-1',
        )?.code,
        ApiErrorCodes.validationError,
      );

      const pickupReq = RecordClientPickupRequest(
        recipientName: 'Alex Rivera',
        note: 'Picked up at front counter',
      );
      expect(
        RecordClientPickupRequest.fromJson(pickupReq.toJson()),
        pickupReq,
      );

      const emptyPickupReq = RecordClientPickupRequest();
      expect(
        RecordClientPickupRequest.fromJson(emptyPickupReq.toJson()),
        emptyPickupReq,
      );

      final clientPickupHandoff = Handoff(
        id: 'handoff-1',
        cateringOrderId: 'ord-1',
        handoffType: HandoffType.clientPickup,
        expectedContainerCount: 3,
        actualContainerCount: 3,
        recipientName: 'Alex Rivera',
        note: 'Picked up at front counter',
        staffMemberId: 'staff-1',
        staffMemberName: 'Jordan Packager',
        stationId: 'station-1',
        occurredAtUtc: DateTime.utc(2026, 12, 18, 18, 5),
      );
      expect(
        Handoff.fromJson(clientPickupHandoff.toJson()),
        clientPickupHandoff,
      );

      final driverLoadHandoff = Handoff(
        id: 'handoff-2',
        cateringOrderId: 'ord-2',
        tripId: 'trip-1',
        handoffType: HandoffType.driverLoad,
        expectedContainerCount: 4,
        actualContainerCount: 3,
        note: 'One cold bin left in fridge',
        staffMemberId: 'driver-1',
        staffMemberName: 'Sam Driver',
        occurredAtUtc: DateTime.utc(2026, 12, 18, 17, 50),
      );
      expect(
        Handoff.fromJson(driverLoadHandoff.toJson()),
        driverLoadHandoff,
      );

      final handoffVariance = CateringVariance(
        id: 'var-handoff-1',
        cateringOrderId: 'ord-2',
        handoffId: 'handoff-2',
        varianceType: VarianceType.shorted,
        reason: 'Only 3 of 4 containers on counter at load time',
        staffMemberId: 'driver-1',
        staffMemberName: 'Sam Driver',
        status: VarianceStatus.open,
        createdAtUtc: DateTime.utc(2026, 12, 18, 17, 50),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 17, 50),
      );
      expect(handoffVariance.scope, VarianceScope.handoff);
      expect(handoffVariance.packItemId, isNull);
      expect(handoffVariance.handoffId, 'handoff-2');
      expect(
        CateringVariance.fromJson(handoffVariance.toJson()),
        handoffVariance,
      );

      expect(
        () => CateringVariance.fromJson(const <String, Object?>{
          'id': 'var-bad',
          'cateringOrderId': 'ord-2',
          'varianceType': 'shorted',
          'reason': 'Missing both',
          'status': 'open',
          'createdAtUtc': '2026-12-18T17:50:00Z',
          'updatedAtUtc': '2026-12-18T17:50:00Z',
        }),
        throwsFormatException,
      );

      final pickedUpSummary = CateringOrderSummary(
        id: 'ord-1',
        orderNumber: 'CO-1051',
        status: CateringOrderStatus.pickedUp,
        clientName: 'Prairie Clinic',
        fulfillmentType: FulfillmentType.pickup,
        handoffAtUtc: DateTime.utc(2026, 12, 18, 18),
        coldReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17),
        hotReadyTargetAtUtc: DateTime.utc(2026, 12, 18, 17, 30),
        packedContainerCount: 3,
        lineCount: 1,
        packItemCount: 2,
        createdAtUtc: DateTime.utc(2026, 12, 18, 12),
        updatedAtUtc: DateTime.utc(2026, 12, 18, 18, 5),
      );
      final detail = CateringOrderDetail(
        order: pickedUpSummary,
        lines: const <CateringOrderLine>[],
        packItems: const <PackItem>[],
        variances: <CateringVariance>[handoffVariance],
        handoffs: <Handoff>[clientPickupHandoff],
      );
      expect(CateringOrderDetail.fromJson(detail.toJson()), detail);
    });
  });
}
