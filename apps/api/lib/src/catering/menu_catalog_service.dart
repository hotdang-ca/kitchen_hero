import 'package:kitchen_hero_api/src/catering/menu_catalog_exceptions.dart';
import 'package:kitchen_hero_api/src/clock.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:postgres/postgres.dart';

final RegExp _uuidPattern = RegExp(
  '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Manages **Menu Items** and their attached **Pack Rules** in PostgreSQL,
/// enforcing mode invariants, transactional rule replacement/reordering, and
/// soft archive/reactivation (no hard delete).
class MenuCatalogService {
  MenuCatalogService({
    required Pool<void> pool,
    Clock? clock,
  })  : _pool = pool,
        _clock = clock ?? systemClock;

  final Pool<void> _pool;
  final Clock _clock;

  Future<List<MenuItem>> listMenuItems({
    bool includeInactive = false,
  }) async {
    return _pool.run((session) async {
      final rows = await session.execute(
        Sql.named('''
          SELECT id
          FROM menu_items
          WHERE (@includeInactive::BOOLEAN OR is_active = TRUE)
          ORDER BY is_active DESC, LOWER(name) ASC, created_at ASC, id ASC
        '''),
        parameters: <String, Object?>{
          'includeInactive': includeInactive,
        },
      );
      final ids = rows.map((row) => row[0]! as String).toList(growable: false);
      return _loadMenuItemsByIds(session, ids);
    });
  }

  Future<MenuItem> getMenuItem({
    required String menuItemId,
  }) async {
    if (!_uuidPattern.hasMatch(menuItemId)) {
      throw MenuCatalogException.notFound();
    }
    return _pool.run((session) async {
      final loaded = await _loadMenuItemsByIds(session, <String>[menuItemId]);
      if (loaded.isEmpty) {
        throw MenuCatalogException.notFound();
      }
      return loaded.single;
    });
  }

  Future<MenuItem> createMenuItem({
    required String actorStaffMemberId,
    required CreateMenuItemRequest request,
  }) async {
    _validateOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final nowUtc = _clock().toUtc();
    final trimmedName = request.name.trim();
    final trimmedSku = _normalizeOptionalString(request.skuOrInvoiceCode);
    final trimmedCategory = _normalizeOptionalString(request.category);

    return _pool.runTx((session) async {
      final inserted = await session.execute(
        Sql.named('''
          INSERT INTO menu_items (
            name,
            sku_or_invoice_code,
            category,
            default_cold_lead_minutes,
            default_hot_lead_minutes,
            is_active,
            created_by_staff_id,
            updated_by_staff_id,
            created_at,
            updated_at
          )
          VALUES (
            @name,
            @sku,
            @category,
            @coldLead,
            @hotLead,
            TRUE,
            @actorId,
            @actorId,
            @nowUtc,
            @nowUtc
          )
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'name': trimmedName,
          'sku': trimmedSku,
          'category': trimmedCategory,
          'coldLead': request.defaultColdLeadMinutes,
          'hotLead': request.defaultHotLeadMinutes,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
      final menuItemId = inserted.single[0]! as String;

      await _insertPackRules(
        session,
        menuItemId: menuItemId,
        packRules: request.packRules,
        nowUtc: nowUtc,
      );

      final loaded = await _loadMenuItemsByIds(session, <String>[menuItemId]);
      return loaded.single;
    });
  }

  Future<MenuItem> updateMenuItem({
    required String actorStaffMemberId,
    required String menuItemId,
    required UpdateMenuItemRequest request,
  }) async {
    if (!_uuidPattern.hasMatch(menuItemId)) {
      throw MenuCatalogException.notFound();
    }

    _validateOrThrow(
      name: request.name,
      packRules: request.packRules,
      defaultColdLeadMinutes: request.defaultColdLeadMinutes,
      defaultHotLeadMinutes: request.defaultHotLeadMinutes,
    );

    final nowUtc = _clock().toUtc();
    final trimmedName = request.name.trim();
    final trimmedSku = _normalizeOptionalString(request.skuOrInvoiceCode);
    final trimmedCategory = _normalizeOptionalString(request.category);

    return _pool.runTx((session) async {
      final updated = await session.execute(
        Sql.named('''
          UPDATE menu_items
          SET name = @name,
              sku_or_invoice_code = @sku,
              category = @category,
              default_cold_lead_minutes = @coldLead,
              default_hot_lead_minutes = @hotLead,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @menuItemId
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'menuItemId': TypedValue(Type.uuid, menuItemId),
          'name': trimmedName,
          'sku': trimmedSku,
          'category': trimmedCategory,
          'coldLead': request.defaultColdLeadMinutes,
          'hotLead': request.defaultHotLeadMinutes,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
      if (updated.isEmpty) {
        throw MenuCatalogException.notFound();
      }

      await session.execute(
        Sql.named('''
          DELETE FROM pack_rules
          WHERE menu_item_id = @menuItemId
        '''),
        parameters: <String, Object?>{
          'menuItemId': TypedValue(Type.uuid, menuItemId),
        },
      );

      await _insertPackRules(
        session,
        menuItemId: menuItemId,
        packRules: request.packRules,
        nowUtc: nowUtc,
      );

      final loaded = await _loadMenuItemsByIds(session, <String>[menuItemId]);
      return loaded.single;
    });
  }

  Future<MenuItem> deactivateMenuItem({
    required String actorStaffMemberId,
    required String menuItemId,
  }) async {
    return _setMenuItemActiveState(
      actorStaffMemberId: actorStaffMemberId,
      menuItemId: menuItemId,
      isActive: false,
    );
  }

  Future<MenuItem> reactivateMenuItem({
    required String actorStaffMemberId,
    required String menuItemId,
  }) async {
    return _setMenuItemActiveState(
      actorStaffMemberId: actorStaffMemberId,
      menuItemId: menuItemId,
      isActive: true,
    );
  }

  Future<MenuItem> _setMenuItemActiveState({
    required String actorStaffMemberId,
    required String menuItemId,
    required bool isActive,
  }) async {
    if (!_uuidPattern.hasMatch(menuItemId)) {
      throw MenuCatalogException.notFound();
    }

    final nowUtc = _clock().toUtc();
    return _pool.runTx((session) async {
      final updated = await session.execute(
        Sql.named('''
          UPDATE menu_items
          SET is_active = @isActive,
              updated_by_staff_id = @actorId,
              updated_at = @nowUtc
          WHERE id = @menuItemId
          RETURNING id
        '''),
        parameters: <String, Object?>{
          'menuItemId': TypedValue(Type.uuid, menuItemId),
          'isActive': isActive,
          'actorId': TypedValue(Type.uuid, actorStaffMemberId),
          'nowUtc': nowUtc,
        },
      );
      if (updated.isEmpty) {
        throw MenuCatalogException.notFound();
      }

      final loaded = await _loadMenuItemsByIds(session, <String>[menuItemId]);
      return loaded.single;
    });
  }

  void _validateOrThrow({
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
      if (validation.isPackRuleError) {
        throw MenuCatalogException.invalidPackRule(validation.message);
      }
      throw MenuCatalogException.validation(validation.message);
    }
  }

  Future<void> _insertPackRules(
    Session session, {
    required String menuItemId,
    required List<PackRuleInput> packRules,
    required DateTime nowUtc,
  }) async {
    for (var i = 0; i < packRules.length; i++) {
      final rule = packRules[i];
      await session.execute(
        Sql.named('''
          INSERT INTO pack_rules (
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
            pack_notes,
            created_at,
            updated_at
          )
          VALUES (
            @menuItemId,
            @sortOrder,
            @componentName,
            @zone,
            @prepHorizon,
            @quantityMode,
            @quantity,
            @ratioDivisor,
            @weightPerUnit,
            @unitLabel,
            @labelTemplate,
            @packNotes,
            @nowUtc,
            @nowUtc
          )
        '''),
        parameters: <String, Object?>{
          'menuItemId': TypedValue(Type.uuid, menuItemId),
          'sortOrder': i,
          'componentName': rule.componentName.trim(),
          'zone': rule.zone.wireValue,
          'prepHorizon': rule.prepHorizon.wireValue,
          'quantityMode': rule.quantityMode.wireValue,
          'quantity': rule.quantity,
          'ratioDivisor': rule.ratioDivisor,
          'weightPerUnit': rule.weightPerUnit,
          'unitLabel': rule.unitLabel.trim(),
          'labelTemplate': _normalizeOptionalString(rule.labelTemplate),
          'packNotes': _normalizeOptionalString(rule.packNotes),
          'nowUtc': nowUtc,
        },
      );
    }
  }

  Future<List<MenuItem>> _loadMenuItemsByIds(
    Session session,
    List<String> ids,
  ) async {
    if (ids.isEmpty) {
      return const <MenuItem>[];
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

    final rulesByMenuItem = <String, List<PackRule>>{};
    for (final row in ruleRows) {
      final menuItemId = row[1]! as String;
      rulesByMenuItem.putIfAbsent(menuItemId, () => <PackRule>[]).add(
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

    final itemsById = <String, MenuItem>{};
    for (final row in itemRows) {
      final id = row[0]! as String;
      itemsById[id] = MenuItem(
        id: id,
        name: row[1]! as String,
        skuOrInvoiceCode: row[2] as String?,
        category: row[3] as String?,
        defaultColdLeadMinutes: row[4] as int?,
        defaultHotLeadMinutes: row[5] as int?,
        isActive: row[6]! as bool,
        packRules: List<PackRule>.unmodifiable(
          rulesByMenuItem[id] ?? const <PackRule>[],
        ),
        createdAtUtc: (row[7]! as DateTime).toUtc(),
        updatedAtUtc: (row[8]! as DateTime).toUtc(),
      );
    }

    return <MenuItem>[
      for (final id in ids)
        if (itemsById.containsKey(id)) itemsById[id]!,
    ];
  }
}

String? _normalizeOptionalString(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}
