import 'dart:async';

import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Live **Checklists** board shared across `Manager/Admin` (with bistro date
/// browsing), `Kitchen`, and `Packaging` operational views.
///
/// Displays live status chips (`Open`, `Overdue`, `Completed`,
/// `Completed Late`), required-item progress (`resolvedRequired / required`),
/// due times, ad-hoc run creation, snapshotted item inspection, and automatic
/// live refresh on incoming `checklists` WebSocket events.
class ChecklistsBoardView extends StatefulWidget {
  const ChecklistsBoardView({
    required this.transport,
    required this.authToken,
    required this.headerTitle,
    this.actingStaffToken,
    this.allowDateNavigation = false,
    this.sectionFilterRole,
    this.onRunSelected,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final String headerTitle;
  final bool allowDateNavigation;
  final StaffRole? sectionFilterRole;
  final void Function(ChecklistRunSummary run)? onRunSelected;

  @override
  State<ChecklistsBoardView> createState() => _ChecklistsBoardViewState();
}

class _ChecklistsBoardViewState extends State<ChecklistsBoardView> {
  List<ChecklistRunSummary> _runs = const <ChecklistRunSummary>[];
  String? _selectedDate;
  String? _todayDate;
  String? _bistroTimezone;
  bool _loading = true;
  String? _errorMessage;

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;

  bool get _isPriorDay =>
      _selectedDate != null &&
      _todayDate != null &&
      _selectedDate != _todayDate;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRuns(showSpinner: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextController = RealtimeConnectionScope.maybeOf(context);
    if (!identical(nextController, _realtimeController)) {
      unawaited(_realtimeSubscription?.cancel());
      _realtimeSubscription = null;
      _realtimeController = nextController;
      if (nextController != null) {
        _realtimeSubscription = nextController.events.listen(_handleEvent);
      }
    }
  }

  @override
  void didUpdateWidget(covariant ChecklistsBoardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authToken != widget.authToken ||
        oldWidget.transport != widget.transport ||
        oldWidget.sectionFilterRole != widget.sectionFilterRole ||
        oldWidget.allowDateNavigation != widget.allowDateNavigation) {
      if (oldWidget.allowDateNavigation != widget.allowDateNavigation &&
          !widget.allowDateNavigation) {
        _selectedDate = null;
      }
      unawaited(_loadRuns(showSpinner: true));
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    super.dispose();
  }

  void _handleEvent(RealtimeEventEnvelope event) {
    if (!mounted) return;
    if (event.topic == EventTopic.checklists) {
      unawaited(_loadRuns(showSpinner: false));
    }
  }

  Future<void> _loadRuns({
    required bool showSpinner,
    String? overrideDate,
  }) async {
    final targetDate = overrideDate ?? _selectedDate;
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final response = await widget.transport.listChecklistRuns(
        token: widget.authToken,
        date: targetDate,
      );
      if (!mounted) return;
      final roleFilter = widget.sectionFilterRole;
      final filteredRuns = roleFilter == null
          ? response.runs
          : response.runs
              .where((run) => run.assignedRoles.contains(roleFilter))
              .toList(growable: false);

      setState(() {
        _selectedDate = response.date;
        _todayDate = response.todayDate;
        _bistroTimezone = response.bistroTimezone;
        _runs = filteredRuns;
        _loading = false;
        _errorMessage = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.error.message;
        _loading = false;
      });
    }
  }

  void _stepDate(int deltaDays) {
    final baseStr = _selectedDate ?? _todayDate;
    if (baseStr == null || !isValidChecklistDate(baseStr)) return;
    final parts = baseStr.split('-');
    final current = DateTime.utc(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
    final next = current.add(Duration(days: deltaDays));
    final nextStr = formatChecklistDate(next);
    if (_todayDate != null && nextStr.compareTo(_todayDate!) > 0) {
      return;
    }
    setState(() {
      _selectedDate = nextStr;
    });
    unawaited(_loadRuns(showSpinner: true, overrideDate: nextStr));
  }

  void _jumpToToday() {
    final today = _todayDate;
    if (today == null) return;
    setState(() {
      _selectedDate = today;
    });
    unawaited(_loadRuns(showSpinner: true, overrideDate: today));
  }

  Future<void> _openStartAdHocDialog() async {
    final started = await showDialog<ChecklistRunDetail>(
      context: context,
      builder: (dialogContext) => _StartAdHocRunDialog(
        transport: widget.transport,
        authToken: widget.authToken,
        actingStaffToken: widget.actingStaffToken,
        sectionFilterRole: widget.sectionFilterRole,
      ),
    );
    if (started != null && mounted) {
      await _loadRuns(showSpinner: false);
    }
  }

  Future<void> _openRunDetail(ChecklistRunSummary run) async {
    final onRunSelected = widget.onRunSelected;
    if (onRunSelected != null) {
      onRunSelected(run);
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _ChecklistRunPreviewDialog(
        transport: widget.transport,
        authToken: widget.authToken,
        runId: run.id,
        isPriorDay: _isPriorDay,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canStartAdHoc = !_isPriorDay;

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: <Widget>[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.headerTitle,
                        style: theme.textTheme.headlineSmall,
                      ),
                      if (_bistroTimezone != null && _selectedDate != null)
                        Text(
                          'Business day $_selectedDate ($_bistroTimezone)',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: <Widget>[
                      SizedBox(
                        height: 56,
                        child: OutlinedButton.icon(
                          key: const Key('checklists_refresh_button'),
                          onPressed: _loading
                              ? null
                              : () => _loadRuns(showSpinner: true),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh'),
                        ),
                      ),
                      if (canStartAdHoc)
                        SizedBox(
                          height: 56,
                          child: FilledButton.icon(
                            key: const Key('start_adhoc_run_button'),
                            onPressed: _openStartAdHocDialog,
                            icon: const Icon(Icons.add_task),
                            label: const Text('Start Ad-Hoc Run'),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              if (widget.allowDateNavigation) ...<Widget>[
                const SizedBox(height: 16),
                _buildDateSelector(theme),
              ],
              if (_isPriorDay) ...<Widget>[
                const SizedBox(height: 12),
                Card(
                  key: const Key('checklists_prior_day_banner'),
                  color: theme.colorScheme.secondaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.history,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Viewing prior business day ($_selectedDate) — '
                            'read-only history.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (_errorMessage != null) ...<Widget>[
                Card(
                  key: const Key('checklists_board_error'),
                  color: theme.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_runs.isEmpty)
                Card(
                  key: const Key('checklists_empty_state'),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'No Checklist Runs for '
                          '${_selectedDate ?? 'today'}.',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _isPriorDay
                              ? 'No Checklist Runs were recorded on this '
                                  'business day.'
                              : 'Scheduled Checklist Runs appear automatically '
                                  'at their configured open time, or you can '
                                  'start an ad-hoc Checklist Run anytime.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _runs
                      .map(
                        (run) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _ChecklistRunCard(
                            run: run,
                            onTap: () => _openRunDetail(run),
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDateSelector(ThemeData theme) {
    final isToday = !_isPriorDay;
    final dateLabel = _selectedDate == null
        ? 'Today'
        : (isToday ? 'Today • $_selectedDate' : _selectedDate!);

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            Row(
              children: <Widget>[
                IconButton(
                  key: const Key('checklists_prev_date_button'),
                  tooltip: 'Previous business day',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: _selectedDate == null ? null : () => _stepDate(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      dateLabel,
                      key: const Key('checklists_selected_date_label'),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('checklists_next_date_button'),
                  tooltip: 'Next business day',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: (_selectedDate == null || isToday)
                      ? null
                      : () => _stepDate(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (!isToday)
              TextButton.icon(
                key: const Key('checklists_today_button'),
                onPressed: _jumpToToday,
                icon: const Icon(Icons.today),
                label: const Text('Today'),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChecklistRunCard extends StatelessWidget {
  const _ChecklistRunCard({
    required this.run,
    required this.onTap,
  });

  final ChecklistRunSummary run;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progressRatio = run.requiredItemsCount == 0
        ? 1.0
        : (run.resolvedRequiredItemsCount / run.requiredItemsCount)
            .clamp(0.0, 1.0);
    final isOverdue = run.status == ChecklistRunStatus.overdue;

    return Card(
      key: Key('checklist_run_card_${run.id}'),
      shape: isOverdue
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.colorScheme.error, width: 1.5),
            )
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  Text(
                    run.title,
                    style: theme.textTheme.titleMedium,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      _RunStatusChip(
                        key: Key('checklist_run_status_${run.id}'),
                        status: run.status,
                      ),
                      Chip(
                        label: Text(run.runType.displayName),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ],
              ),
              if (run.description != null &&
                  run.description!.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  run.description!,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: LinearProgressIndicator(
                      value: progressRatio,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${run.resolvedRequiredItemsCount} / '
                    '${run.requiredItemsCount} required',
                    key: Key('checklist_run_progress_${run.id}'),
                    style: theme.textTheme.labelLarge,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 6,
                children: <Widget>[
                  Text(
                    run.dueAtUtc == null
                        ? 'No deadline'
                        : 'Due ${_formatUtcClock(run.dueAtUtc!)}',
                    key: Key('checklist_run_due_${run.id}'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isOverdue ? theme.colorScheme.error : null,
                      fontWeight: isOverdue ? FontWeight.w600 : null,
                    ),
                  ),
                  Text(
                    'Roles: '
                    '${run.assignedRoles.map((r) => r.displayName).join(', ')}',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (run.defaultStationName != null)
                    Text(
                      'Station: ${run.defaultStationName}',
                      style: theme.textTheme.bodySmall,
                    ),
                  if (run.startedByStaffMemberName != null)
                    Text(
                      'Started by ${run.startedByStaffMemberName}',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RunStatusChip extends StatelessWidget {
  const _RunStatusChip({
    required this.status,
    super.key,
  });

  final ChecklistRunStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (Color bg, Color fg) = switch (status) {
      ChecklistRunStatus.open => (
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
        ),
      ChecklistRunStatus.overdue => (
          scheme.errorContainer,
          scheme.onErrorContainer,
        ),
      ChecklistRunStatus.completed => (
          scheme.tertiaryContainer,
          scheme.onTertiaryContainer,
        ),
      ChecklistRunStatus.completedLate => (
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
        ),
    };

    return Chip(
      backgroundColor: bg,
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      label: Text(
        status.displayName,
        style: TextStyle(color: fg, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _StartAdHocRunDialog extends StatefulWidget {
  const _StartAdHocRunDialog({
    required this.transport,
    required this.authToken,
    this.actingStaffToken,
    this.sectionFilterRole,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final StaffRole? sectionFilterRole;

  @override
  State<_StartAdHocRunDialog> createState() => _StartAdHocRunDialogState();
}

class _StartAdHocRunDialogState extends State<_StartAdHocRunDialog> {
  List<ChecklistTemplate> _templates = const <ChecklistTemplate>[];
  String? _selectedTemplateId;
  final TextEditingController _dueMinutesController = TextEditingController();
  bool _loading = true;
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTemplates());
  }

  @override
  void dispose() {
    _dueMinutesController.dispose();
    super.dispose();
  }

  Future<void> _loadTemplates() async {
    try {
      final allActive = await widget.transport.listChecklistTemplates(
        token: widget.authToken,
      );
      if (!mounted) return;
      final roleFilter = widget.sectionFilterRole;
      final eligible = allActive
          .where(
            (t) =>
                t.isActive &&
                (roleFilter == null || t.assignedRoles.contains(roleFilter)),
          )
          .toList(growable: false);
      setState(() {
        _templates = eligible;
        _selectedTemplateId = eligible.isNotEmpty ? eligible.first.id : null;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.error.message;
        _loading = false;
      });
    }
  }

  Future<void> _submit() async {
    final templateId = _selectedTemplateId;
    if (templateId == null) {
      setState(() {
        _errorMessage = 'Select a Checklist Template to start.';
      });
      return;
    }

    DateTime? dueAtUtc;
    final rawMinutes = _dueMinutesController.text.trim();
    if (rawMinutes.isNotEmpty) {
      final parsedMinutes = int.tryParse(rawMinutes);
      if (parsedMinutes == null || parsedMinutes <= 0) {
        setState(() {
          _errorMessage =
              'Optional deadline must be a positive number of minutes.';
        });
        return;
      }
      dueAtUtc = DateTime.now().toUtc().add(Duration(minutes: parsedMinutes));
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final created = await widget.transport.startAdHocChecklistRun(
        token: widget.authToken,
        actingStaffToken: widget.actingStaffToken,
        request: StartAdHocChecklistRunRequest(
          templateId: templateId,
          dueAtUtc: dueAtUtc,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.error.message;
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Start Ad-Hoc Checklist Run'),
      content: SizedBox(
        width: 460,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_errorMessage != null) ...<Widget>[
                      Text(
                        _errorMessage!,
                        key: const Key('adhoc_run_error'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_templates.isEmpty)
                      const Text(
                        'No active Checklist Templates are available for this '
                        'Role.',
                      )
                    else ...<Widget>[
                      Text(
                        'Choose an active Checklist Template',
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      ..._templates.map((template) {
                        final selected = template.id == _selectedTemplateId;
                        return Card(
                          color: selected
                              ? theme.colorScheme.primaryContainer
                              : null,
                          child: ListTile(
                            key: Key('adhoc_template_option_${template.id}'),
                            selected: selected,
                            title: Text(template.title),
                            subtitle: Text(
                              '${template.items.length} items • '
                              '${template.scheduleType.displayName}',
                            ),
                            trailing: selected
                                ? const Icon(Icons.check_circle)
                                : const Icon(Icons.radio_button_unchecked),
                            onTap: _submitting
                                ? null
                                : () {
                                    setState(() {
                                      _selectedTemplateId = template.id;
                                    });
                                  },
                          ),
                        );
                      }),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('adhoc_due_minutes_field'),
                        controller: _dueMinutesController,
                        enabled: !_submitting,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Optional deadline (minutes from now)',
                          hintText: 'Leave blank for no deadline',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_start_adhoc_run_button'),
          onPressed:
              (_loading || _submitting || _templates.isEmpty) ? null : _submit,
          child: const Text('Start Run'),
        ),
      ],
    );
  }
}

class _ChecklistRunPreviewDialog extends StatefulWidget {
  const _ChecklistRunPreviewDialog({
    required this.transport,
    required this.authToken,
    required this.runId,
    required this.isPriorDay,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String runId;
  final bool isPriorDay;

  @override
  State<_ChecklistRunPreviewDialog> createState() =>
      _ChecklistRunPreviewDialogState();
}

class _ChecklistRunPreviewDialogState
    extends State<_ChecklistRunPreviewDialog> {
  ChecklistRunDetail? _detail;
  String? _errorMessage;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDetail());
  }

  Future<void> _loadDetail() async {
    try {
      final detail = await widget.transport.fetchChecklistRun(
        token: widget.authToken,
        runId: widget.runId,
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.error.message;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = _detail;
    return AlertDialog(
      title: Text(detail?.run.title ?? 'Checklist Run'),
      content: SizedBox(
        width: 520,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            : _errorMessage != null
                ? Text(
                    _errorMessage!,
                    style: TextStyle(color: theme.colorScheme.error),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: <Widget>[
                            _RunStatusChip(status: detail!.run.status),
                            Chip(
                              label: Text('v${detail.run.templateVersion}'),
                              visualDensity: VisualDensity.compact,
                            ),
                            Chip(
                              label: Text(detail.run.runType.displayName),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        ...detail.items.map(
                          (item) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              item.state.isResolved
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                            ),
                            title: Text(item.label),
                            subtitle: Text(_describeItem(item)),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
      actions: <Widget>[
        FilledButton(
          key: const Key('close_run_detail_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  String _describeItem(ChecklistRunItem item) {
    final parts = <String>[
      item.state.displayName,
      if (!item.isRequired) 'Optional',
      if (item.itemType == ChecklistItemType.measurement)
        _formatMeasurementBounds(item),
      if (item.photoRequirement != ChecklistPhotoRequirement.none)
        'Photo: ${item.photoRequirement.displayName}',
    ];
    return parts.join(' • ');
  }

  String _formatMeasurementBounds(ChecklistRunItem item) {
    final unit = item.measurementUnit ?? '';
    final min = item.minValue;
    final max = item.maxValue;
    if (min != null && max != null) {
      return '${_fmtNum(min)}–${_fmtNum(max)} $unit'.trim();
    }
    if (min != null) {
      return '≥ ${_fmtNum(min)} $unit'.trim();
    }
    if (max != null) {
      return '≤ ${_fmtNum(max)} $unit'.trim();
    }
    return unit.isEmpty ? 'Measurement' : 'Unit: $unit';
  }
}

String _fmtNum(double value) {
  return value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();
}

String _formatUtcClock(DateTime utc) {
  final t = utc.toUtc();
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return '$hh:$mm UTC';
}
