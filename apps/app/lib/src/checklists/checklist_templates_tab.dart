import 'dart:async';

import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Templates** tab inside the `Manager/Admin` workspace.
///
/// Renders all active and archived **Checklist Templates** in read-only mode
/// for **Managers**, and adds the full **Admin** Template Builder (create,
/// edit with in-place version increment, reorder items, schedule configuration,
/// and deactivate/reactivate actions) for **Admins**.
class ChecklistTemplatesTab extends StatefulWidget {
  const ChecklistTemplatesTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ChecklistTemplatesTab> createState() => _ChecklistTemplatesTabState();
}

class _ChecklistTemplatesTabState extends State<ChecklistTemplatesTab> {
  List<ChecklistTemplate> _templates = const <ChecklistTemplate>[];
  List<StationSummary> _stations = const <StationSummary>[];
  bool _loading = true;
  bool _mutating = false;
  String? _listErrorMessage;

  // Builder state (Admin-only).
  bool _builderOpen = false;
  ChecklistTemplate? _editingTemplate;
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _openTimeController = TextEditingController();
  final TextEditingController _dueTimeController = TextEditingController();
  final Set<StaffRole> _selectedRoles = <StaffRole>{};
  String? _defaultStationId;
  ChecklistScheduleType _scheduleType = ChecklistScheduleType.adHoc;
  final Set<int> _selectedWeekdays = <int>{};
  final List<_DraftTemplateItem> _draftItems = <_DraftTemplateItem>[];
  String? _builderErrorMessage;
  int _draftItemSequence = 0;

  bool get _isAdmin => widget.staffMember.hasRole(StaffRole.admin);

  @override
  void initState() {
    super.initState();
    unawaited(_loadData());
  }

  @override
  void didUpdateWidget(covariant ChecklistTemplatesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken ||
        oldWidget.transport != widget.transport) {
      unawaited(_loadData());
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _openTimeController.dispose();
    _dueTimeController.dispose();
    _clearDraftItems();
    super.dispose();
  }

  void _clearDraftItems() {
    for (final item in _draftItems) {
      item.dispose();
    }
    _draftItems.clear();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _listErrorMessage = null;
    });

    try {
      final templates = await widget.transport.listChecklistTemplates(
        token: widget.accessToken,
        includeInactive: true,
      );
      var stations = _stations;
      if (_isAdmin) {
        try {
          stations = await widget.transport.listStations(
            accessToken: widget.accessToken,
          );
        } on ApiException {
          // Keep templates accessible even if station listing is unavailable.
        }
      }
      if (!mounted) return;
      setState(() {
        _templates = templates;
        _stations = stations;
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

  void _openNewTemplateBuilder() {
    _clearDraftItems();
    _editingTemplate = null;
    _titleController.clear();
    _descriptionController.clear();
    _openTimeController.text = '07:00';
    _dueTimeController.text = '09:00';
    _selectedRoles
      ..clear()
      ..add(StaffRole.cook);
    _defaultStationId = null;
    _scheduleType = ChecklistScheduleType.adHoc;
    _selectedWeekdays.clear();
    _draftItems.add(
      _DraftTemplateItem(
        draftId: ++_draftItemSequence,
        itemType: ChecklistItemType.checkbox,
      ),
    );
    setState(() {
      _builderOpen = true;
      _builderErrorMessage = null;
    });
  }

  void _openEditTemplateBuilder(ChecklistTemplate template) {
    _clearDraftItems();
    _editingTemplate = template;
    _titleController.text = template.title;
    _descriptionController.text = template.description ?? '';
    _openTimeController.text = template.openTime ?? '07:00';
    _dueTimeController.text = template.dueTime ?? '09:00';
    _selectedRoles
      ..clear()
      ..addAll(template.assignedRoles);
    _defaultStationId = template.defaultStationId;
    _scheduleType = template.scheduleType;
    _selectedWeekdays
      ..clear()
      ..addAll(template.weeklyDays ?? const <int>[]);
    for (final item in template.items) {
      _draftItems.add(
        _DraftTemplateItem.fromTemplateItem(
          draftId: ++_draftItemSequence,
          item: item,
        ),
      );
    }
    if (_draftItems.isEmpty) {
      _draftItems.add(
        _DraftTemplateItem(
          draftId: ++_draftItemSequence,
          itemType: ChecklistItemType.checkbox,
        ),
      );
    }
    setState(() {
      _builderOpen = true;
      _builderErrorMessage = null;
    });
  }

  void _closeBuilder() {
    _clearDraftItems();
    setState(() {
      _builderOpen = false;
      _editingTemplate = null;
      _builderErrorMessage = null;
    });
  }

  void _addDraftItem(ChecklistItemType type) {
    setState(() {
      _draftItems.add(
        _DraftTemplateItem(
          draftId: ++_draftItemSequence,
          itemType: type,
        ),
      );
      _builderErrorMessage = null;
    });
  }

  void _removeDraftItem(int index) {
    if (index < 0 || index >= _draftItems.length) return;
    setState(() {
      _draftItems.removeAt(index).dispose();
      _builderErrorMessage = null;
    });
  }

  void _moveDraftItem(int fromIndex, int toIndex) {
    if (fromIndex < 0 ||
        fromIndex >= _draftItems.length ||
        toIndex < 0 ||
        toIndex >= _draftItems.length) {
      return;
    }
    setState(() {
      final moved = _draftItems.removeAt(fromIndex);
      _draftItems.insert(toIndex, moved);
    });
  }

  Future<void> _saveTemplate() async {
    final parsedItems = <ChecklistTemplateItemInput>[];
    for (var i = 0; i < _draftItems.length; i++) {
      final draft = _draftItems[i];
      final position = i + 1;
      if (draft.itemType == ChecklistItemType.measurement) {
        final rawMin = draft.minController.text.trim();
        final rawMax = draft.maxController.text.trim();
        double? minValue;
        double? maxValue;
        if (rawMin.isNotEmpty) {
          minValue = double.tryParse(rawMin);
          if (minValue == null || !minValue.isFinite) {
            setState(() {
              _builderErrorMessage =
                  'Item #$position minimum bound must be a valid number.';
            });
            return;
          }
        }
        if (rawMax.isNotEmpty) {
          maxValue = double.tryParse(rawMax);
          if (maxValue == null || !maxValue.isFinite) {
            setState(() {
              _builderErrorMessage =
                  'Item #$position maximum bound must be a valid number.';
            });
            return;
          }
        }
        parsedItems.add(
          ChecklistTemplateItemInput(
            label: draft.labelController.text,
            itemType: ChecklistItemType.measurement,
            measurementUnit: draft.unitController.text.trim().isEmpty
                ? null
                : draft.unitController.text.trim(),
            minValue: minValue,
            maxValue: maxValue,
            photoRequirement: draft.photoRequirement,
            isRequired: draft.isRequired,
          ),
        );
      } else {
        parsedItems.add(
          ChecklistTemplateItemInput(
            label: draft.labelController.text,
            itemType: ChecklistItemType.checkbox,
            photoRequirement: draft.photoRequirement,
            isRequired: draft.isRequired,
          ),
        );
      }
    }

    final orderedRoles =
        StaffRole.values.where(_selectedRoles.contains).toList(growable: false);
    final openTime = _scheduleType.requiresTimeWindow
        ? _openTimeController.text.trim()
        : null;
    final dueTime = _scheduleType.requiresTimeWindow
        ? _dueTimeController.text.trim()
        : null;
    final weeklyDays = _scheduleType == ChecklistScheduleType.weekly
        ? (_selectedWeekdays.toList()..sort())
        : null;

    final validationError = validateChecklistTemplateInput(
      title: _titleController.text,
      assignedRoles: orderedRoles,
      scheduleType: _scheduleType,
      openTime: openTime,
      dueTime: dueTime,
      weeklyDays: weeklyDays,
      items: parsedItems,
    );
    if (validationError != null) {
      setState(() {
        _builderErrorMessage = validationError;
      });
      return;
    }

    setState(() {
      _mutating = true;
      _builderErrorMessage = null;
    });

    try {
      final description = _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim();
      final editing = _editingTemplate;
      if (editing == null) {
        await widget.transport.createChecklistTemplate(
          accessToken: widget.accessToken,
          request: CreateChecklistTemplateRequest(
            title: _titleController.text.trim(),
            description: description,
            assignedRoles: orderedRoles,
            defaultStationId: _defaultStationId,
            scheduleType: _scheduleType,
            openTime: openTime,
            dueTime: dueTime,
            weeklyDays: weeklyDays,
            items: parsedItems,
          ),
        );
      } else {
        await widget.transport.updateChecklistTemplate(
          accessToken: widget.accessToken,
          templateId: editing.id,
          request: UpdateChecklistTemplateRequest(
            title: _titleController.text.trim(),
            description: description,
            assignedRoles: orderedRoles,
            defaultStationId: _defaultStationId,
            scheduleType: _scheduleType,
            openTime: openTime,
            dueTime: dueTime,
            weeklyDays: weeklyDays,
            items: parsedItems,
          ),
        );
      }
      if (!mounted) return;
      _closeBuilder();
      setState(() {
        _mutating = false;
      });
      await _loadData();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _builderErrorMessage = error.error.message;
        _mutating = false;
      });
    }
  }

  Future<void> _toggleActive(ChecklistTemplate template) async {
    setState(() {
      _mutating = true;
      _listErrorMessage = null;
    });

    try {
      if (template.isActive) {
        await widget.transport.deactivateChecklistTemplate(
          accessToken: widget.accessToken,
          templateId: template.id,
        );
      } else {
        await widget.transport.reactivateChecklistTemplate(
          accessToken: widget.accessToken,
          templateId: template.id,
        );
      }
      if (!mounted) return;
      setState(() {
        _mutating = false;
      });
      await _loadData();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _listErrorMessage = error.error.message;
        _mutating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: _builderOpen && _isAdmin
              ? _buildTemplateBuilder(context)
              : _buildTemplateList(context),
        ),
      ),
    );
  }

  Widget _buildTemplateList(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'Checklist Templates',
                  style: theme.textTheme.titleLarge,
                ),
                if (!_isAdmin) ...<Widget>[
                  const SizedBox(width: 12),
                  const Chip(
                    label: Text('Read-only'),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('refresh_templates_button'),
                  onPressed: _loading || _mutating ? null : _loadData,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
                if (_isAdmin)
                  FilledButton.icon(
                    key: const Key('new_template_button'),
                    onPressed: _mutating ? null : _openNewTemplateBuilder,
                    icon: const Icon(Icons.add),
                    label: const Text('New Template'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _isAdmin
              ? 'Create, version, schedule, and archive reusable Checklist '
                  'Templates for kitchen, packaging, and delivery routines.'
              : 'View active and archived Checklist Templates in read-only '
                  'mode.',
          style: theme.textTheme.bodyMedium,
        ),
        if (_listErrorMessage != null) ...<Widget>[
          const SizedBox(height: 16),
          Card(
            key: const Key('checklist_templates_error'),
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _listErrorMessage!,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_templates.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _isAdmin
                    ? 'No Checklist Templates yet. Select "New Template" to '
                        'build your first opening, line, or closing routine.'
                    : 'No Checklist Templates have been configured yet.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          )
        else
          for (final template in _templates) ...<Widget>[
            _buildTemplateCard(context, template),
            const SizedBox(height: 12),
          ],
      ],
    );
  }

  Widget _buildTemplateCard(
    BuildContext context,
    ChecklistTemplate template,
  ) {
    final theme = Theme.of(context);
    final rolesLabel =
        template.assignedRoles.map((role) => role.displayName).join(', ');

    return Card(
      key: Key('template_card_${template.id}'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  template.title,
                  style: theme.textTheme.titleMedium,
                ),
                Chip(
                  label: Text('v${template.version}'),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  label: Text(template.isActive ? 'Active' : 'Archived'),
                  backgroundColor: template.isActive
                      ? theme.colorScheme.secondaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            if (template.description != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                template.description!,
                style: theme.textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: <Widget>[
                Text(
                  'Schedule: ${_formatScheduleSummary(template)}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  'Roles: $rolesLabel',
                  style: theme.textTheme.bodySmall,
                ),
                if (template.defaultStationName != null)
                  Text(
                    'Default Station: ${template.defaultStationName}',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 10),
            Text(
              'Items (${template.items.length})',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < template.items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${i + 1}. ${_formatItemSummary(template.items[i])}',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            if (_isAdmin) ...<Widget>[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: Key('edit_template_${template.id}'),
                    onPressed: _mutating
                        ? null
                        : () => _openEditTemplateBuilder(template),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                  if (template.isActive)
                    OutlinedButton.icon(
                      key: Key('deactivate_template_${template.id}'),
                      onPressed:
                          _mutating ? null : () => _toggleActive(template),
                      icon: const Icon(Icons.archive_outlined),
                      label: const Text('Deactivate'),
                    )
                  else
                    FilledButton.tonalIcon(
                      key: Key('reactivate_template_${template.id}'),
                      onPressed:
                          _mutating ? null : () => _toggleActive(template),
                      icon: const Icon(Icons.unarchive_outlined),
                      label: const Text('Reactivate'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTemplateBuilder(BuildContext context) {
    final theme = Theme.of(context);
    final editing = _editingTemplate;

    final stationItems = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(
        child: Text('None (Any eligible Station)'),
      ),
      for (final station in _stations)
        DropdownMenuItem<String?>(
          value: station.id,
          child: Text('${station.name} (${station.defaultView.displayName})'),
        ),
    ];
    final hasSelectedStation = _defaultStationId == null ||
        _stations.any((station) => station.id == _defaultStationId);
    if (!hasSelectedStation && _defaultStationId != null) {
      stationItems.add(
        DropdownMenuItem<String?>(
          value: _defaultStationId,
          child: Text(
            editing?.defaultStationName ?? _defaultStationId!,
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    editing == null
                        ? 'New Checklist Template'
                        : 'Edit Checklist Template (v${editing.version})',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  key: const Key('cancel_template_builder_button'),
                  onPressed: _mutating ? null : _closeBuilder,
                  child: const Text('Cancel'),
                ),
              ],
            ),
            if (editing != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Saving changes increments this template to '
                'v${editing.version + 1} without altering existing Checklist '
                'Runs.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_builderErrorMessage != null) ...<Widget>[
              const SizedBox(height: 16),
              Card(
                key: const Key('template_builder_error'),
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _builderErrorMessage!,
                    style: TextStyle(color: theme.colorScheme.onErrorContainer),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              key: const Key('template_title_field'),
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Template Title',
                hintText: 'e.g. Opening Kitchen',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('template_description_field'),
              controller: _descriptionController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            Text('Assigned Roles', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final role in StaffRole.values)
                  FilterChip(
                    key: Key('template_role_${role.wireValue}'),
                    label: Text(role.displayName),
                    selected: _selectedRoles.contains(role),
                    onSelected: _mutating
                        ? null
                        : (selected) {
                            setState(() {
                              if (selected) {
                                _selectedRoles.add(role);
                              } else {
                                _selectedRoles.remove(role);
                              }
                            });
                          },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Default Station (optional)',
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  key: const Key('template_default_station_dropdown'),
                  isExpanded: true,
                  value: _defaultStationId,
                  items: stationItems,
                  onChanged: _mutating
                      ? null
                      : (value) {
                          setState(() {
                            _defaultStationId = value;
                          });
                        },
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Schedule', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final type in ChecklistScheduleType.values)
                  ChoiceChip(
                    key: Key('template_schedule_${type.wireValue}'),
                    label: Text(type.displayName),
                    selected: _scheduleType == type,
                    onSelected: _mutating
                        ? null
                        : (selected) {
                            if (!selected) return;
                            setState(() {
                              _scheduleType = type;
                            });
                          },
                  ),
              ],
            ),
            if (_scheduleType.requiresTimeWindow) ...<Widget>[
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('template_open_time_field'),
                      controller: _openTimeController,
                      decoration: const InputDecoration(
                        labelText: 'Open Time (HH:MM)',
                        hintText: '07:00',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      key: const Key('template_due_time_field'),
                      controller: _dueTimeController,
                      decoration: const InputDecoration(
                        labelText: 'Due Time (HH:MM)',
                        hintText: '09:30',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_scheduleType == ChecklistScheduleType.weekly) ...<Widget>[
              const SizedBox(height: 12),
              Text('Weekdays', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final day in allChecklistWeekdays)
                    FilterChip(
                      key: Key('template_weekday_$day'),
                      label: Text(checklistWeekdayShortLabel(day)),
                      selected: _selectedWeekdays.contains(day),
                      onSelected: _mutating
                          ? null
                          : (selected) {
                              setState(() {
                                if (selected) {
                                  _selectedWeekdays.add(day);
                                } else {
                                  _selectedWeekdays.remove(day);
                                }
                              });
                            },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 16),
            Text(
              'Checklist Items (${_draftItems.length})',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < _draftItems.length; i++) ...<Widget>[
              _buildDraftItemCard(context, _draftItems[i], i),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                OutlinedButton.icon(
                  key: const Key('add_checkbox_item_button'),
                  onPressed: _mutating
                      ? null
                      : () => _addDraftItem(ChecklistItemType.checkbox),
                  icon: const Icon(Icons.check_box_outlined),
                  label: const Text('Add Checkbox Item'),
                ),
                OutlinedButton.icon(
                  key: const Key('add_measurement_item_button'),
                  onPressed: _mutating
                      ? null
                      : () => _addDraftItem(ChecklistItemType.measurement),
                  icon: const Icon(Icons.thermostat_outlined),
                  label: const Text('Add Measurement Item'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                FilledButton.icon(
                  key: const Key('save_template_button'),
                  onPressed: _mutating ? null : _saveTemplate,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(
                    editing == null ? 'Save Template' : 'Save New Version',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftItemCard(
    BuildContext context,
    _DraftTemplateItem draft,
    int index,
  ) {
    final theme = Theme.of(context);
    return Card(
      key: ValueKey<int>(draft.draftId),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Item ${index + 1}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: Key('move_item_up_$index'),
                  tooltip: 'Move up',
                  onPressed: _mutating || index == 0
                      ? null
                      : () => _moveDraftItem(index, index - 1),
                  icon: const Icon(Icons.arrow_upward),
                ),
                IconButton(
                  key: Key('move_item_down_$index'),
                  tooltip: 'Move down',
                  onPressed: _mutating || index == _draftItems.length - 1
                      ? null
                      : () => _moveDraftItem(index, index + 1),
                  icon: const Icon(Icons.arrow_downward),
                ),
                IconButton(
                  key: Key('remove_item_$index'),
                  tooltip: 'Remove item',
                  onPressed: _mutating ? null : () => _removeDraftItem(index),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: Key('item_label_$index'),
              controller: draft.labelController,
              decoration: const InputDecoration(
                labelText: 'Item Label',
                hintText: 'e.g. Walk-in cooler temperature',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                ChoiceChip(
                  key: Key('item_type_checkbox_$index'),
                  label: const Text('Checkbox'),
                  selected: draft.itemType == ChecklistItemType.checkbox,
                  onSelected: _mutating
                      ? null
                      : (selected) {
                          if (!selected) return;
                          setState(() {
                            draft.itemType = ChecklistItemType.checkbox;
                          });
                        },
                ),
                ChoiceChip(
                  key: Key('item_type_measurement_$index'),
                  label: const Text('Measurement'),
                  selected: draft.itemType == ChecklistItemType.measurement,
                  onSelected: _mutating
                      ? null
                      : (selected) {
                          if (!selected) return;
                          setState(() {
                            draft.itemType = ChecklistItemType.measurement;
                          });
                        },
                ),
              ],
            ),
            if (draft.itemType == ChecklistItemType.measurement) ...<Widget>[
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    flex: 2,
                    child: TextField(
                      key: Key('item_unit_$index'),
                      controller: draft.unitController,
                      decoration: const InputDecoration(
                        labelText: 'Unit',
                        hintText: '°C',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: Key('item_min_$index'),
                      controller: draft.minController,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Min',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: Key('item_max_$index'),
                      controller: draft.maxController,
                      keyboardType: const TextInputType.numberWithOptions(
                        signed: true,
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Max',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Text('Photo Requirement', style: theme.textTheme.labelMedium),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final req in ChecklistPhotoRequirement.values)
                  ChoiceChip(
                    key: Key('item_photo_${req.wireValue}_$index'),
                    label: Text(req.displayName),
                    selected: draft.photoRequirement == req,
                    onSelected: _mutating
                        ? null
                        : (selected) {
                            if (!selected) return;
                            setState(() {
                              draft.photoRequirement = req;
                            });
                          },
                  ),
              ],
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              key: Key('item_required_$index'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Required for run completion'),
              value: draft.isRequired,
              onChanged: _mutating
                  ? null
                  : (value) {
                      setState(() {
                        draft.isRequired = value ?? true;
                      });
                    },
            ),
          ],
        ),
      ),
    );
  }

  String _formatScheduleSummary(ChecklistTemplate template) {
    switch (template.scheduleType) {
      case ChecklistScheduleType.adHoc:
        return 'Ad-hoc';
      case ChecklistScheduleType.daily:
        return 'Daily • ${template.openTime}–${template.dueTime}';
      case ChecklistScheduleType.weekdays:
        return 'Weekdays (Mon–Fri) • ${template.openTime}–${template.dueTime}';
      case ChecklistScheduleType.weekly:
        final days = (template.weeklyDays ?? const <int>[])
            .map(checklistWeekdayShortLabel)
            .join(', ');
        return 'Weekly ($days) • ${template.openTime}–${template.dueTime}';
    }
  }

  String _formatItemSummary(ChecklistTemplateItem item) {
    final parts = <String>[item.label];
    if (item.itemType == ChecklistItemType.checkbox) {
      parts.add('Checkbox');
    } else {
      final unit = item.measurementUnit ?? '';
      final bounds = _formatBounds(item.minValue, item.maxValue, unit);
      parts.add('Measurement ($bounds)');
    }
    if (item.photoRequirement != ChecklistPhotoRequirement.none) {
      parts.add('${item.photoRequirement.displayName} photo');
    }
    if (!item.isRequired) {
      parts.add('Optional');
    }
    return parts.join(' • ');
  }

  String _formatBounds(double? min, double? max, String unit) {
    String fmt(double v) =>
        v == v.truncateToDouble() ? v.toInt().toString() : v.toString();
    if (min != null && max != null) {
      return '${fmt(min)}–${fmt(max)} $unit'.trim();
    }
    if (min != null) {
      return '>= ${fmt(min)} $unit'.trim();
    }
    if (max != null) {
      return '<= ${fmt(max)} $unit'.trim();
    }
    return unit;
  }
}

class _DraftTemplateItem {
  _DraftTemplateItem({
    required this.draftId,
    required this.itemType,
    String label = '',
    String unit = '',
    String minText = '',
    String maxText = '',
    this.photoRequirement = ChecklistPhotoRequirement.none,
    this.isRequired = true,
  })  : labelController = TextEditingController(text: label),
        unitController = TextEditingController(text: unit),
        minController = TextEditingController(text: minText),
        maxController = TextEditingController(text: maxText);

  factory _DraftTemplateItem.fromTemplateItem({
    required int draftId,
    required ChecklistTemplateItem item,
  }) {
    String formatNum(double? v) {
      if (v == null) return '';
      return v == v.truncateToDouble() ? v.toInt().toString() : v.toString();
    }

    return _DraftTemplateItem(
      draftId: draftId,
      itemType: item.itemType,
      label: item.label,
      unit: item.measurementUnit ?? '',
      minText: formatNum(item.minValue),
      maxText: formatNum(item.maxValue),
      photoRequirement: item.photoRequirement,
      isRequired: item.isRequired,
    );
  }

  final int draftId;
  ChecklistItemType itemType;
  final TextEditingController labelController;
  final TextEditingController unitController;
  final TextEditingController minController;
  final TextEditingController maxController;
  ChecklistPhotoRequirement photoRequirement;
  bool isRequired;

  void dispose() {
    labelController.dispose();
    unitController.dispose();
    minController.dispose();
    maxController.dispose();
  }
}
