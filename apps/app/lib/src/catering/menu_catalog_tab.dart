import 'dart:async';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Catalog** tab pane inside `ManagerAdminWorkspace`.
///
/// Renders active and archived **Menu Items** and their attached **Pack Rules**
/// in read-only mode for **Managers**, and adds the full **Admin** builder
/// (create, edit with transactional Pack Rule replacement/reordering, live
/// sample-quantity preview via [PackRuleCalculator], and soft
/// archive/reactivate) for **Admins**.
class MenuCatalogTab extends StatefulWidget {
  const MenuCatalogTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<MenuCatalogTab> createState() => _MenuCatalogTabState();
}

class _MenuCatalogTabState extends State<MenuCatalogTab> {
  static const PackRuleCalculator _calculator = PackRuleCalculator();

  List<MenuItem> _menuItems = const <MenuItem>[];
  bool _loading = true;
  bool _mutating = false;
  String? _listErrorMessage;

  // Admin builder state.
  bool _builderOpen = false;
  MenuItem? _editingMenuItem;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _skuController = TextEditingController();
  final TextEditingController _categoryController = TextEditingController();
  final TextEditingController _coldLeadController = TextEditingController();
  final TextEditingController _hotLeadController = TextEditingController();
  final TextEditingController _previewQuantityController =
      TextEditingController(text: '25');
  final List<_DraftPackRule> _draftRules = <_DraftPackRule>[];
  String? _builderErrorMessage;
  int _draftRuleSequence = 0;

  bool get _isAdmin => widget.staffMember.hasRole(StaffRole.admin);

  @override
  void initState() {
    super.initState();
    _previewQuantityController.addListener(_handlePreviewChanged);
    unawaited(_loadCatalog());
  }

  @override
  void didUpdateWidget(covariant MenuCatalogTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken ||
        oldWidget.transport != widget.transport) {
      unawaited(_loadCatalog());
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _skuController.dispose();
    _categoryController.dispose();
    _coldLeadController.dispose();
    _hotLeadController.dispose();
    _previewQuantityController
      ..removeListener(_handlePreviewChanged)
      ..dispose();
    _clearDraftRules();
    super.dispose();
  }

  void _handlePreviewChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _clearDraftRules() {
    for (final rule in _draftRules) {
      rule.dispose();
    }
    _draftRules.clear();
  }

  Future<void> _loadCatalog() async {
    setState(() {
      _loading = true;
      _listErrorMessage = null;
    });

    try {
      final items = await widget.transport.listMenuItems(
        accessToken: widget.accessToken,
        includeInactive: true,
      );
      if (!mounted) return;
      setState(() {
        _menuItems = items;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _listErrorMessage = error.error.message;
        _loading = false;
      });
    }
  }

  void _openNewMenuItemBuilder() {
    _clearDraftRules();
    _nameController.clear();
    _skuController.clear();
    _categoryController.clear();
    _coldLeadController.clear();
    _hotLeadController.clear();
    _previewQuantityController.text = '25';
    _draftRules.add(_createDraftRule());
    setState(() {
      _editingMenuItem = null;
      _builderOpen = true;
      _builderErrorMessage = null;
    });
  }

  void _openEditMenuItemBuilder(MenuItem item) {
    _clearDraftRules();
    _nameController.text = item.name;
    _skuController.text = item.skuOrInvoiceCode ?? '';
    _categoryController.text = item.category ?? '';
    _coldLeadController.text = item.defaultColdLeadMinutes?.toString() ?? '';
    _hotLeadController.text = item.defaultHotLeadMinutes?.toString() ?? '';
    _previewQuantityController.text = '25';
    if (item.packRules.isEmpty) {
      _draftRules.add(_createDraftRule());
    } else {
      for (final rule in item.packRules) {
        _draftRules.add(_createDraftRule(from: rule));
      }
    }
    setState(() {
      _editingMenuItem = item;
      _builderOpen = true;
      _builderErrorMessage = null;
    });
  }

  void _closeBuilder() {
    _clearDraftRules();
    setState(() {
      _builderOpen = false;
      _editingMenuItem = null;
      _builderErrorMessage = null;
    });
  }

  _DraftPackRule _createDraftRule({PackRule? from}) {
    final draft = _DraftPackRule(
      keyId: ++_draftRuleSequence,
      componentName: from?.componentName ?? '',
      zone: from?.zone ?? PackZone.dry,
      prepHorizon: from?.prepHorizon ?? PackPrepHorizon.advance,
      quantityMode: from?.quantityMode ?? PackQuantityMode.fixed,
      quantityText:
          from?.quantity == null ? '' : _formatInputNumber(from!.quantity!),
      ratioDivisorText: from?.ratioDivisor?.toString() ?? '',
      weightPerUnitText: from?.weightPerUnit == null
          ? ''
          : _formatInputNumber(from!.weightPerUnit!),
      unitLabel: from?.unitLabel ?? '',
      labelTemplate: from?.labelTemplate ?? '',
      packNotes: from?.packNotes ?? '',
      onChanged: _handlePreviewChanged,
    );
    return draft;
  }

  void _addDraftRule() {
    setState(() {
      _draftRules.add(_createDraftRule());
    });
  }

  void _removeDraftRule(int index) {
    if (_draftRules.length <= 1) return;
    setState(() {
      _draftRules.removeAt(index).dispose();
    });
  }

  void _moveDraftRule(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _draftRules.length) return;
    setState(() {
      final rule = _draftRules.removeAt(index);
      _draftRules.insert(target, rule);
    });
  }

  ({List<PackRuleInput>? rules, String? error}) _buildRuleInputs() {
    final inputs = <PackRuleInput>[];
    for (var i = 0; i < _draftRules.length; i++) {
      final draft = _draftRules[i];
      final position = i + 1;
      final parsed = draft.toInput(position: position);
      if (parsed.error != null) {
        return (rules: null, error: parsed.error);
      }
      inputs.add(parsed.input!);
    }
    return (rules: inputs, error: null);
  }

  Future<void> _saveMenuItem() async {
    final coldLead = _parseOptionalPositiveInt(
      _coldLeadController.text,
      fieldLabel: 'Default Cold lead time (min)',
    );
    if (coldLead.error != null) {
      setState(() => _builderErrorMessage = coldLead.error);
      return;
    }
    final hotLead = _parseOptionalPositiveInt(
      _hotLeadController.text,
      fieldLabel: 'Default Hot lead time (min)',
    );
    if (hotLead.error != null) {
      setState(() => _builderErrorMessage = hotLead.error);
      return;
    }

    final builtRules = _buildRuleInputs();
    if (builtRules.error != null) {
      setState(() => _builderErrorMessage = builtRules.error);
      return;
    }

    final validationError = validateMenuItemInput(
      name: _nameController.text,
      packRules: builtRules.rules!,
      defaultColdLeadMinutes: coldLead.value,
      defaultHotLeadMinutes: hotLead.value,
    );
    if (validationError != null) {
      setState(() => _builderErrorMessage = validationError);
      return;
    }

    setState(() {
      _mutating = true;
      _builderErrorMessage = null;
    });

    try {
      final editing = _editingMenuItem;
      if (editing == null) {
        await widget.transport.createMenuItem(
          accessToken: widget.accessToken,
          request: CreateMenuItemRequest(
            name: _nameController.text.trim(),
            skuOrInvoiceCode: _optionalText(_skuController.text),
            category: _optionalText(_categoryController.text),
            defaultColdLeadMinutes: coldLead.value,
            defaultHotLeadMinutes: hotLead.value,
            packRules: builtRules.rules!,
          ),
        );
      } else {
        await widget.transport.updateMenuItem(
          accessToken: widget.accessToken,
          menuItemId: editing.id,
          request: UpdateMenuItemRequest(
            name: _nameController.text.trim(),
            skuOrInvoiceCode: _optionalText(_skuController.text),
            category: _optionalText(_categoryController.text),
            defaultColdLeadMinutes: coldLead.value,
            defaultHotLeadMinutes: hotLead.value,
            packRules: builtRules.rules!,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _mutating = false;
        _builderOpen = false;
        _editingMenuItem = null;
      });
      await _loadCatalog();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _mutating = false;
        _builderErrorMessage = error.error.message;
      });
    }
  }

  Future<void> _toggleArchive(MenuItem item) async {
    setState(() {
      _mutating = true;
      _listErrorMessage = null;
    });
    try {
      if (item.isActive) {
        await widget.transport.deactivateMenuItem(
          accessToken: widget.accessToken,
          menuItemId: item.id,
        );
      } else {
        await widget.transport.reactivateMenuItem(
          accessToken: widget.accessToken,
          menuItemId: item.id,
        );
      }
      if (!mounted) return;
      setState(() => _mutating = false);
      await _loadCatalog();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _mutating = false;
        _listErrorMessage = error.error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const Key('menu_catalog_tab_view'),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Menu Items & Pack Rules',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _isAdmin
                            ? 'Create, edit, archive, and preview Pack Rules '
                                'for catering Menu Items.'
                            : 'Read-only view of catering Menu Items and '
                                'attached Pack Rules.',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                  if (_isAdmin && !_builderOpen)
                    FilledButton.icon(
                      key: const Key('menu_catalog_new_button'),
                      onPressed: _mutating ? null : _openNewMenuItemBuilder,
                      icon: const Icon(Icons.add),
                      label: const Text('New Menu Item'),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (_builderOpen && _isAdmin) ...<Widget>[
                _buildBuilderCard(context),
                const SizedBox(height: 16),
              ],
              if (_listErrorMessage != null) ...<Widget>[
                Card(
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            _listErrorMessage!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: _loadCatalog,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (_loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: CircularProgressIndicator(),
                  ),
                )
              else if (_menuItems.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _isAdmin
                          ? 'No Menu Items in the catalog yet. Select '
                              '"New Menu Item" to add your first catering '
                              'offering and Pack Rules.'
                          : 'No Menu Items have been configured yet.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final item in _menuItems) ...<Widget>[
                      _buildMenuItemCard(context, item),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBuilderCard(BuildContext context) {
    final theme = Theme.of(context);
    final isEditing = _editingMenuItem != null;
    return Card(
      key: const Key('menu_catalog_builder_card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              isEditing ? 'Edit Menu Item' : 'New Menu Item',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('menu_item_name_field'),
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Menu Item name *',
                hintText: 'e.g. Bison Stew Buffet',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                SizedBox(
                  width: 240,
                  child: TextField(
                    key: const Key('menu_item_sku_field'),
                    controller: _skuController,
                    decoration: const InputDecoration(
                      labelText: 'SKU / Invoice code',
                      hintText: 'e.g. CAT-BISON-01',
                    ),
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: TextField(
                    key: const Key('menu_item_category_field'),
                    controller: _categoryController,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      hintText: 'e.g. Hot Entrees',
                    ),
                  ),
                ),
                SizedBox(
                  width: 190,
                  child: TextField(
                    key: const Key('menu_item_cold_lead_field'),
                    controller: _coldLeadController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Cold lead override (min)',
                    ),
                  ),
                ),
                SizedBox(
                  width: 190,
                  child: TextField(
                    key: const Key('menu_item_hot_lead_field'),
                    controller: _hotLeadController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Hot lead override (min)',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text('Pack Rules', style: theme.textTheme.titleMedium),
                OutlinedButton.icon(
                  key: const Key('menu_catalog_add_rule_button'),
                  onPressed: _mutating ? null : _addDraftRule,
                  icon: const Icon(Icons.add),
                  label: const Text('Add Pack Rule'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _draftRules.length; i++) ...<Widget>[
              _buildDraftRuleCard(context, _draftRules[i], i),
              const SizedBox(height: 12),
            ],
            _buildLivePreviewSection(context),
            if (_builderErrorMessage != null) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                _builderErrorMessage!,
                key: const Key('menu_catalog_builder_error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: <Widget>[
                OutlinedButton(
                  key: const Key('menu_catalog_cancel_button'),
                  onPressed: _mutating ? null : _closeBuilder,
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  key: const Key('menu_catalog_save_button'),
                  onPressed: _mutating ? null : _saveMenuItem,
                  child: Text(isEditing ? 'Save Changes' : 'Create Menu Item'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftRuleCard(
    BuildContext context,
    _DraftPackRule draft,
    int index,
  ) {
    final theme = Theme.of(context);
    return Card(
      key: ValueKey<int>(draft.keyId),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Pack Rule #${index + 1}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: Key('pack_rule_move_up_$index'),
                  tooltip: 'Move up',
                  onPressed:
                      index == 0 ? null : () => _moveDraftRule(index, -1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  key: Key('pack_rule_move_down_$index'),
                  tooltip: 'Move down',
                  onPressed: index == _draftRules.length - 1
                      ? null
                      : () => _moveDraftRule(index, 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                IconButton(
                  key: Key('pack_rule_remove_$index'),
                  tooltip: 'Remove Pack Rule',
                  onPressed: _draftRules.length <= 1
                      ? null
                      : () => _removeDraftRule(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                SizedBox(
                  width: 240,
                  child: TextField(
                    key: Key('pack_rule_component_field_$index'),
                    controller: draft.componentNameController,
                    decoration: const InputDecoration(
                      labelText: 'Component name *',
                      hintText: 'e.g. Cutlery Set',
                    ),
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: DropdownButtonFormField<PackZone>(
                    key: Key('pack_rule_zone_dropdown_$index'),
                    initialValue: draft.zone,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Zone'),
                    items: PackZone.values
                        .map(
                          (z) => DropdownMenuItem<PackZone>(
                            value: z,
                            child: Text(z.displayName),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => draft.zone = value);
                    },
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: DropdownButtonFormField<PackPrepHorizon>(
                    key: Key('pack_rule_horizon_dropdown_$index'),
                    initialValue: draft.prepHorizon,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Prep horizon'),
                    items: PackPrepHorizon.values
                        .map(
                          (h) => DropdownMenuItem<PackPrepHorizon>(
                            value: h,
                            child: Text(h.displayName),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => draft.prepHorizon = value);
                    },
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: DropdownButtonFormField<PackQuantityMode>(
                    key: Key('pack_rule_mode_dropdown_$index'),
                    initialValue: draft.quantityMode,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Quantity mode'),
                    items: PackQuantityMode.values
                        .map(
                          (m) => DropdownMenuItem<PackQuantityMode>(
                            value: m,
                            child: Text(m.displayName),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => draft.quantityMode = value);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: <Widget>[
                if (draft.quantityMode != PackQuantityMode.weightPerUnit)
                  SizedBox(
                    width: 150,
                    child: TextField(
                      key: Key('pack_rule_quantity_field_$index'),
                      controller: draft.quantityController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Quantity *',
                      ),
                    ),
                  ),
                if (draft.quantityMode == PackQuantityMode.ratio)
                  SizedBox(
                    width: 170,
                    child: TextField(
                      key: Key('pack_rule_ratio_divisor_field_$index'),
                      controller: draft.ratioDivisorController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Per N guests/units *',
                      ),
                    ),
                  ),
                if (draft.quantityMode == PackQuantityMode.weightPerUnit)
                  SizedBox(
                    width: 170,
                    child: TextField(
                      key: Key('pack_rule_weight_field_$index'),
                      controller: draft.weightPerUnitController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Weight per unit *',
                      ),
                    ),
                  ),
                SizedBox(
                  width: 150,
                  child: TextField(
                    key: Key('pack_rule_unit_label_field_$index'),
                    controller: draft.unitLabelController,
                    decoration: const InputDecoration(
                      labelText: 'Unit label *',
                      hintText: 'g, tongs, tray',
                    ),
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: TextField(
                    key: Key('pack_rule_label_template_field_$index'),
                    controller: draft.labelTemplateController,
                    decoration: const InputDecoration(
                      labelText: 'Label template (optional)',
                    ),
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: TextField(
                    key: Key('pack_rule_notes_field_$index'),
                    controller: draft.packNotesController,
                    decoration: const InputDecoration(
                      labelText: 'Pack notes (optional)',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreviewSection(BuildContext context) {
    final theme = Theme.of(context);
    final sampleQty = int.tryParse(_previewQuantityController.text.trim());
    final validInputs = <PackRuleInput>[];
    for (var i = 0; i < _draftRules.length; i++) {
      final parsed = _draftRules[i].toInput(position: i + 1);
      if (parsed.input != null &&
          validatePackRuleInput(parsed.input!) == null) {
        validInputs.add(parsed.input!);
      }
    }

    final previewItems =
        (sampleQty != null && sampleQty > 0 && validInputs.isNotEmpty)
            ? _calculator.previewForRules(
                packRules: validInputs,
                sampleQuantity: sampleQty,
              )
            : const <CalculatedPackItem>[];

    return Container(
      key: const Key('pack_rule_preview_list'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                'Live Pack List Preview',
                style: theme.textTheme.titleSmall,
              ),
              SizedBox(
                width: 140,
                child: TextField(
                  key: const Key('pack_rule_preview_quantity_field'),
                  controller: _previewQuantityController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Sample qty',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (sampleQty == null || sampleQty <= 0)
            Text(
              'Enter a positive sample quantity to preview calculated Pack '
              'Items.',
              style: theme.textTheme.bodySmall,
            )
          else if (previewItems.isEmpty)
            Text(
              'Complete at least one valid Pack Rule above to preview '
              'calculated Pack Items.',
              style: theme.textTheme.bodySmall,
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final item in previewItems)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '• ${item.formattedQuantity} — ${item.componentName} '
                      '(${item.zone.displayName} · '
                      '${item.prepHorizon.displayName})',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildMenuItemCard(BuildContext context, MenuItem item) {
    final theme = Theme.of(context);
    final ruleCount = item.packRules.length;
    final ruleLabel = ruleCount == 1 ? '1 Pack Rule' : '$ruleCount Pack Rules';

    return Card(
      key: Key('menu_item_card_${item.id}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      item.name,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(width: 8),
                    Chip(
                      label: Text(item.isActive ? 'Active' : 'Archived'),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 8),
                    Chip(
                      label: Text(ruleLabel),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                if (_isAdmin)
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: Key('menu_item_edit_${item.id}'),
                        onPressed: _mutating
                            ? null
                            : () => _openEditMenuItemBuilder(item),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Edit'),
                      ),
                      if (item.isActive)
                        OutlinedButton.icon(
                          key: Key('menu_item_archive_${item.id}'),
                          onPressed:
                              _mutating ? null : () => _toggleArchive(item),
                          icon: const Icon(Icons.archive_outlined, size: 18),
                          label: const Text('Archive'),
                        )
                      else
                        FilledButton.tonalIcon(
                          key: Key('menu_item_reactivate_${item.id}'),
                          onPressed:
                              _mutating ? null : () => _toggleArchive(item),
                          icon: const Icon(Icons.unarchive_outlined, size: 18),
                          label: const Text('Reactivate'),
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: <Widget>[
                if (item.skuOrInvoiceCode != null)
                  Text(
                    'SKU/Invoice: ${item.skuOrInvoiceCode}',
                    style: theme.textTheme.bodySmall,
                  ),
                if (item.category != null)
                  Text(
                    'Category: ${item.category}',
                    style: theme.textTheme.bodySmall,
                  ),
                if (item.defaultColdLeadMinutes != null)
                  Text(
                    'Cold lead: ${item.defaultColdLeadMinutes} min',
                    style: theme.textTheme.bodySmall,
                  ),
                if (item.defaultHotLeadMinutes != null)
                  Text(
                    'Hot lead: ${item.defaultHotLeadMinutes} min',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            if (item.packRules.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 8),
              for (final rule in item.packRules)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '• ${rule.componentName} — '
                        '${_describeRuleFormula(rule)} '
                        '(${rule.zone.displayName} · '
                        '${rule.prepHorizon.displayName})',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (rule.labelTemplate != null || rule.packNotes != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 14, top: 2),
                          child: Text(
                            <String>[
                              if (rule.labelTemplate != null)
                                'Label: ${rule.labelTemplate}',
                              if (rule.packNotes != null)
                                'Notes: ${rule.packNotes}',
                            ].join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DraftPackRule {
  _DraftPackRule({
    required this.keyId,
    required String componentName,
    required this.zone,
    required this.prepHorizon,
    required this.quantityMode,
    required String quantityText,
    required String ratioDivisorText,
    required String weightPerUnitText,
    required String unitLabel,
    required String labelTemplate,
    required String packNotes,
    required this.onChanged,
  })  : componentNameController = TextEditingController(text: componentName),
        quantityController = TextEditingController(text: quantityText),
        ratioDivisorController = TextEditingController(text: ratioDivisorText),
        weightPerUnitController =
            TextEditingController(text: weightPerUnitText),
        unitLabelController = TextEditingController(text: unitLabel),
        labelTemplateController = TextEditingController(text: labelTemplate),
        packNotesController = TextEditingController(text: packNotes) {
    componentNameController.addListener(onChanged);
    quantityController.addListener(onChanged);
    ratioDivisorController.addListener(onChanged);
    weightPerUnitController.addListener(onChanged);
    unitLabelController.addListener(onChanged);
    labelTemplateController.addListener(onChanged);
    packNotesController.addListener(onChanged);
  }

  final int keyId;
  final VoidCallback onChanged;
  final TextEditingController componentNameController;
  final TextEditingController quantityController;
  final TextEditingController ratioDivisorController;
  final TextEditingController weightPerUnitController;
  final TextEditingController unitLabelController;
  final TextEditingController labelTemplateController;
  final TextEditingController packNotesController;
  PackZone zone;
  PackPrepHorizon prepHorizon;
  PackQuantityMode quantityMode;

  ({PackRuleInput? input, String? error}) toInput({required int position}) {
    double? quantity;
    int? ratioDivisor;
    double? weightPerUnit;

    switch (quantityMode) {
      case PackQuantityMode.fixed:
      case PackQuantityMode.perUnit:
        quantity = double.tryParse(quantityController.text.trim());
        if (quantity == null) {
          return (
            input: null,
            error: 'Pack Rule #$position requires a valid numeric quantity.',
          );
        }
      case PackQuantityMode.ratio:
        quantity = double.tryParse(quantityController.text.trim());
        ratioDivisor = int.tryParse(ratioDivisorController.text.trim());
        if (quantity == null || ratioDivisor == null) {
          return (
            input: null,
            error: 'Pack Rule #$position requires a valid quantity and '
                'positive integer ratio divisor.',
          );
        }
      case PackQuantityMode.weightPerUnit:
        weightPerUnit = double.tryParse(weightPerUnitController.text.trim());
        if (weightPerUnit == null) {
          return (
            input: null,
            error: 'Pack Rule #$position requires a valid numeric weight per '
                'unit.',
          );
        }
    }

    return (
      input: PackRuleInput(
        componentName: componentNameController.text.trim(),
        zone: zone,
        prepHorizon: prepHorizon,
        quantityMode: quantityMode,
        quantity: quantity,
        ratioDivisor: ratioDivisor,
        weightPerUnit: weightPerUnit,
        unitLabel: unitLabelController.text.trim(),
        labelTemplate: _optionalText(labelTemplateController.text),
        packNotes: _optionalText(packNotesController.text),
      ),
      error: null,
    );
  }

  void dispose() {
    componentNameController
      ..removeListener(onChanged)
      ..dispose();
    quantityController
      ..removeListener(onChanged)
      ..dispose();
    ratioDivisorController
      ..removeListener(onChanged)
      ..dispose();
    weightPerUnitController
      ..removeListener(onChanged)
      ..dispose();
    unitLabelController
      ..removeListener(onChanged)
      ..dispose();
    labelTemplateController
      ..removeListener(onChanged)
      ..dispose();
    packNotesController
      ..removeListener(onChanged)
      ..dispose();
  }
}

String? _optionalText(String raw) {
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

({int? value, String? error}) _parseOptionalPositiveInt(
  String raw, {
  required String fieldLabel,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return (value: null, error: null);
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null || parsed <= 0) {
    return (
      value: null,
      error: '$fieldLabel must be a positive whole number.',
    );
  }
  return (value: parsed, error: null);
}

String _formatInputNumber(double value) {
  return value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();
}

String _describeRuleFormula(PackRule rule) {
  return switch (rule.quantityMode) {
    PackQuantityMode.fixed =>
      'Fixed ${formatPackQuantity(rule.quantity!, rule.unitLabel)}',
    PackQuantityMode.perUnit =>
      '${formatPackQuantity(rule.quantity!, rule.unitLabel)} per unit',
    PackQuantityMode.ratio =>
      '${formatPackQuantity(rule.quantity!, rule.unitLabel)} per '
          '${rule.ratioDivisor} units',
    PackQuantityMode.weightPerUnit =>
      '${formatPackQuantity(rule.weightPerUnit!, rule.unitLabel)} per unit',
  };
}
