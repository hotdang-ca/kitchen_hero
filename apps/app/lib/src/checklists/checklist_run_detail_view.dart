import 'dart:async';

import 'package:kitchen_hero_app/src/checklists/checklist_item_photo_gallery.dart';
import 'package:kitchen_hero_app/src/checklists/checklist_time_formatting.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_acting_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared Material 3 status badge for a [ChecklistRunStatus].
class ChecklistRunStatusChip extends StatelessWidget {
  const ChecklistRunStatusChip({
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

/// Interactive, collaborative **Checklist Run** detail runner with
/// glove-friendly (`>= 56px`) item controls, out-of-range measurement
/// highlights, per-item attribution captions, prior-day read-only banners,
/// live `checklists` WebSocket synchronization, and an expandable
/// **Item Audit Log** panel.
class ChecklistRunDetailView extends StatefulWidget {
  const ChecklistRunDetailView({
    required this.transport,
    required this.authToken,
    required this.runId,
    this.actingStaffToken,
    this.isPriorDay = false,
    this.readOnly = false,
    this.shrinkWrap = false,
    this.onClose,
    this.onInteractionBlocked,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final String runId;
  final bool isPriorDay;
  final bool readOnly;
  final bool shrinkWrap;
  final VoidCallback? onClose;

  /// Optional callback invoked when a Staff Member taps an interactive control
  /// while [readOnly] is true (e.g. paired Station neutral mode prompting for
  /// avatar + 4-digit PIN). When null and [readOnly] is true, mutation
  /// controls are hidden/locked.
  final VoidCallback? onInteractionBlocked;

  @override
  State<ChecklistRunDetailView> createState() => _ChecklistRunDetailViewState();
}

class _ChecklistRunDetailViewState extends State<ChecklistRunDetailView> {
  ChecklistRunDetail? _detail;
  bool _loading = true;
  String? _errorMessage;
  final Set<String> _mutatingItemIds = <String>{};
  final Map<String, String> _itemErrors = <String, String>{};

  bool _auditLogExpanded = false;
  bool _auditLogLoading = false;
  String? _auditLogError;
  List<ChecklistItemEvent> _auditEvents = const <ChecklistItemEvent>[];

  RealtimeConnectionController? _realtimeController;
  StreamSubscription<RealtimeEventEnvelope>? _realtimeSubscription;
  OfflineWriteQueueController? _offlineQueueController;
  StreamSubscription<OfflineQueueSyncedEvent>? _offlineSyncedSubscription;

  bool get _isLockedReadOnly =>
      widget.isPriorDay ||
      (widget.readOnly && widget.onInteractionBlocked == null);

  bool get _promptOnInteract =>
      !widget.isPriorDay &&
      widget.readOnly &&
      widget.onInteractionBlocked != null;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDetail(showSpinner: true));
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
    final nextQueue = OfflineWriteQueueScope.maybeOf(context);
    if (!identical(nextQueue, _offlineQueueController)) {
      unawaited(_offlineSyncedSubscription?.cancel());
      _offlineSyncedSubscription = null;
      _offlineQueueController = nextQueue;
      if (nextQueue != null) {
        _offlineSyncedSubscription = nextQueue.syncedEvents.listen((event) {
          if (!mounted) return;
          if (event.entry.operationType ==
                  OfflineMutationOperationType.updateChecklistRunItem &&
              event.entry.payload['runId'] == widget.runId) {
            unawaited(_loadDetail(showSpinner: false));
            if (_auditLogExpanded) {
              unawaited(_loadAuditLog(showSpinner: false));
            }
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ChecklistRunDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runId != widget.runId ||
        oldWidget.authToken != widget.authToken ||
        oldWidget.transport != widget.transport) {
      _auditEvents = const <ChecklistItemEvent>[];
      _auditLogError = null;
      unawaited(_loadDetail(showSpinner: true));
      if (_auditLogExpanded) {
        unawaited(_loadAuditLog(showSpinner: true));
      }
    }
  }

  @override
  void dispose() {
    unawaited(_realtimeSubscription?.cancel());
    _realtimeSubscription = null;
    unawaited(_offlineSyncedSubscription?.cancel());
    _offlineSyncedSubscription = null;
    super.dispose();
  }

  void _handleEvent(RealtimeEventEnvelope event) {
    if (!mounted) return;
    if (event.topic != EventTopic.checklists) return;
    final payloadRunId = event.payload['runId'];
    if (payloadRunId != null && payloadRunId != widget.runId) {
      return;
    }
    unawaited(_loadDetail(showSpinner: false));
    if (_auditLogExpanded) {
      unawaited(_loadAuditLog(showSpinner: false));
    }
  }

  Future<void> _loadDetail({required bool showSpinner}) async {
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }
    try {
      final detail = await widget.transport.fetchChecklistRun(
        token: widget.authToken,
        runId: widget.runId,
      );
      if (!mounted) return;
      setState(() {
        _detail = detail;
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

  Future<void> _loadAuditLog({required bool showSpinner}) async {
    if (showSpinner && mounted) {
      setState(() {
        _auditLogLoading = true;
        _auditLogError = null;
      });
    }
    try {
      final events = await widget.transport.fetchChecklistRunEvents(
        token: widget.authToken,
        runId: widget.runId,
      );
      if (!mounted) return;
      setState(() {
        _auditEvents = events;
        _auditLogLoading = false;
        _auditLogError = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _auditLogError = error.error.message;
        _auditLogLoading = false;
      });
    }
  }

  void _toggleAuditLog() {
    final nextExpanded = !_auditLogExpanded;
    setState(() {
      _auditLogExpanded = nextExpanded;
    });
    if (nextExpanded) {
      unawaited(_loadAuditLog(showSpinner: _auditEvents.isEmpty));
    }
  }

  Future<void> _updateItem(
    ChecklistRunItem item,
    UpdateChecklistRunItemRequest request,
  ) async {
    if (_isLockedReadOnly) return;
    if (_promptOnInteract) {
      widget.onInteractionBlocked?.call();
      return;
    }

    setState(() {
      _mutatingItemIds.add(item.id);
      _itemErrors.remove(item.id);
      _errorMessage = null;
    });

    try {
      final queue = OfflineWriteQueueScope.maybeOf(context);
      final acting = StationActingScope.maybeOf(context)?.actingSession;
      final OfflineMutationResult<ChecklistRunDetail> result;
      if (queue != null) {
        result = await queue.executeOrQueue<ChecklistRunDetail>(
          operationType: OfflineMutationOperationType.updateChecklistRunItem,
          endpoint: 'PATCH ${checklistRunItemPath(widget.runId, item.id)}',
          payload: <String, Object?>{
            'runId': widget.runId,
            'itemId': item.id,
            'request': request.toJson(),
          },
          summary: 'Update "${item.label}" (${request.state.wireValue})',
          actingStaffId: acting?.staffMember.id,
          actingStaffDisplayName: acting?.staffMember.displayName,
          actingStaffToken: widget.actingStaffToken,
          execute: (idempotencyKey) => widget.transport.updateChecklistRunItem(
            token: widget.authToken,
            actingStaffToken: widget.actingStaffToken,
            runId: widget.runId,
            itemId: item.id,
            request: request,
            idempotencyKey: idempotencyKey,
          ),
        );
      } else {
        final updated = await widget.transport.updateChecklistRunItem(
          token: widget.authToken,
          actingStaffToken: widget.actingStaffToken,
          runId: widget.runId,
          itemId: item.id,
          request: request,
        );
        result = OfflineMutationResult<ChecklistRunDetail>.synced(updated);
      }
      if (!mounted) return;
      if (result.isQueued) {
        setState(() {
          _detail = _applyOptimisticChecklistUpdate(_detail, item.id, request);
          _mutatingItemIds.remove(item.id);
          _itemErrors.remove(item.id);
          _errorMessage = null;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Saved offline — queued for sync.'),
          ),
        );
        return;
      }
      setState(() {
        _detail = result.value;
        _mutatingItemIds.remove(item.id);
        _itemErrors.remove(item.id);
        _errorMessage = null;
      });
      if (_auditLogExpanded) {
        unawaited(_loadAuditLog(showSpinner: false));
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _mutatingItemIds.remove(item.id);
        _itemErrors[item.id] = error.error.message;
        _errorMessage = error.error.message;
      });
    }
  }

  ChecklistRunDetail? _applyOptimisticChecklistUpdate(
    ChecklistRunDetail? current,
    String itemId,
    UpdateChecklistRunItemRequest request,
  ) {
    if (current == null) return null;
    final nextItems = current.items.map((existing) {
      if (existing.id != itemId) return existing;
      final outOfRange = request.state == ChecklistRunItemState.measured &&
          request.measurementValue != null &&
          ((existing.minValue != null &&
                  request.measurementValue! < existing.minValue!) ||
              (existing.maxValue != null &&
                  request.measurementValue! > existing.maxValue!));
      return ChecklistRunItem(
        id: existing.id,
        runId: existing.runId,
        templateItemId: existing.templateItemId,
        sortOrder: existing.sortOrder,
        label: existing.label,
        itemType: existing.itemType,
        measurementUnit: existing.measurementUnit,
        minValue: existing.minValue,
        maxValue: existing.maxValue,
        photoRequirement: existing.photoRequirement,
        isRequired: existing.isRequired,
        state: request.state,
        measurementValue: request.measurementValue,
        isOutOfRange: outOfRange,
        naReason: request.reason,
        note: request.note,
        updatedByStaffMemberId: existing.updatedByStaffMemberId,
        updatedByStaffMemberName: existing.updatedByStaffMemberName,
        updatedAtStationId: existing.updatedAtStationId,
        updatedAtStationName: existing.updatedAtStationName,
        updatedAtUtc: DateTime.now().toUtc(),
        photos: existing.photos,
      );
    }).toList(growable: false);
    return ChecklistRunDetail(run: current.run, items: nextItems);
  }

  Future<void> _openMarkNaDialog(ChecklistRunItem item) async {
    if (_isLockedReadOnly) return;
    if (_promptOnInteract) {
      widget.onInteractionBlocked?.call();
      return;
    }

    final result = await showDialog<({String reason, String? note})>(
      context: context,
      builder: (dialogContext) => _MarkNaDialog(
        itemLabel: item.label,
        initialReason: item.naReason,
        initialNote: item.note,
      ),
    );
    if (result == null || !mounted) return;
    await _updateItem(
      item,
      UpdateChecklistRunItemRequest(
        state: ChecklistRunItemState.notApplicable,
        reason: result.reason,
        note: result.note,
      ),
    );
  }

  Future<void> _openNoteDialog(ChecklistRunItem item) async {
    if (_isLockedReadOnly) return;
    if (_promptOnInteract) {
      widget.onInteractionBlocked?.call();
      return;
    }

    final editedNote = await showDialog<String?>(
      context: context,
      builder: (dialogContext) => _ItemNoteDialog(
        itemLabel: item.label,
        initialNote: item.note,
      ),
    );
    if (editedNote == null || !mounted) return;
    final trimmed = editedNote.trim();
    await _updateItem(
      item,
      UpdateChecklistRunItemRequest(
        state: item.state,
        measurementValue: item.state == ChecklistRunItemState.measured
            ? item.measurementValue
            : null,
        reason: item.state == ChecklistRunItemState.notApplicable
            ? item.naReason
            : null,
        note: trimmed.isEmpty ? null : trimmed,
      ),
    );
  }

  void _handlePhotoDetailUpdated(String itemId, ChecklistRunDetail updated) {
    if (!mounted) return;
    setState(() {
      _detail = updated;
      _itemErrors.remove(itemId);
      _errorMessage = null;
    });
    if (_auditLogExpanded) {
      unawaited(_loadAuditLog(showSpinner: false));
    }
  }

  Widget? _buildItemAttachmentSlot(
    BuildContext context,
    ChecklistRunItem item,
  ) {
    if (item.photoRequirement == ChecklistPhotoRequirement.none) {
      return null;
    }
    return ChecklistItemPhotoGallery(
      transport: widget.transport,
      authToken: widget.authToken,
      actingStaffToken: widget.actingStaffToken,
      runId: widget.runId,
      item: item,
      isLocked: _isLockedReadOnly,
      promptOnInteract: _promptOnInteract,
      onInteractionBlocked: widget.onInteractionBlocked,
      onDetailUpdated: (updated) => _handlePhotoDetailUpdated(item.id, updated),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = _detail;

    final content = ConstrainedBox(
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
              if (widget.onClose != null)
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    key: const Key('close_run_detail_button'),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.arrow_back),
                    label: const Text('Back to Checklists'),
                  ),
                ),
              SizedBox(
                height: 56,
                child: OutlinedButton.icon(
                  key: const Key('run_detail_refresh_button'),
                  onPressed: _loading
                      ? null
                      : () {
                          unawaited(_loadDetail(showSpinner: true));
                          if (_auditLogExpanded) {
                            unawaited(_loadAuditLog(showSpinner: true));
                          }
                        },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_errorMessage != null) ...<Widget>[
            Card(
              key: const Key('run_detail_error'),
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
          if (_loading && detail == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (detail != null) ...<Widget>[
            _buildRunHeaderCard(theme, detail.run),
            if (widget.isPriorDay) ...<Widget>[
              const SizedBox(height: 12),
              Card(
                key: const Key('run_detail_prior_day_banner'),
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.lock_outline,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          detail.run.status.isCompleted
                              ? 'Completed Checklist Run from prior '
                                  'business day '
                                  '(${detail.run.scheduledDate}) — locked '
                                  'read-only.'
                              : 'Viewing prior business day '
                                  '(${detail.run.scheduledDate}) — '
                                  'read-only.',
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
            ...detail.items.map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ChecklistRunItemCard(
                  item: item,
                  isLocked: _isLockedReadOnly,
                  isSaving: _mutatingItemIds.contains(item.id),
                  inlineError: _itemErrors[item.id],
                  attachmentSlot: _buildItemAttachmentSlot(context, item),
                  onCheck: () => _updateItem(
                    item,
                    UpdateChecklistRunItemRequest(
                      state: ChecklistRunItemState.checked,
                      note: item.note,
                    ),
                  ),
                  onMeasure: (reading) => _updateItem(
                    item,
                    UpdateChecklistRunItemRequest(
                      state: ChecklistRunItemState.measured,
                      measurementValue: reading,
                      note: item.note,
                    ),
                  ),
                  onUncheck: () => _updateItem(
                    item,
                    const UpdateChecklistRunItemRequest(
                      state: ChecklistRunItemState.pending,
                    ),
                  ),
                  onMarkNa: () => _openMarkNaDialog(item),
                  onEditNote: () => _openNoteDialog(item),
                ),
              ),
            ),
            const SizedBox(height: 8),
            _buildAuditLogPanel(theme),
          ],
        ],
      ),
    );

    if (widget.shrinkWrap) {
      return content;
    }

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: content,
      ),
    );
  }

  Widget _buildRunHeaderCard(ThemeData theme, ChecklistRunSummary run) {
    final progressRatio = run.requiredItemsCount == 0
        ? 1.0
        : (run.resolvedRequiredItemsCount / run.requiredItemsCount)
            .clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: <Widget>[
                Text(
                  run.title,
                  style: theme.textTheme.headlineSmall,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    ChecklistRunStatusChip(
                      key: const Key('run_detail_status_chip'),
                      status: run.status,
                    ),
                    Chip(
                      label: Text('v${run.templateVersion}'),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text(run.runType.displayName),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (run.outOfRangeItemsCount > 0)
                      Chip(
                        key: const Key('run_detail_out_of_range_summary'),
                        backgroundColor: theme.colorScheme.errorContainer,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: theme.colorScheme.onErrorContainer,
                        ),
                        label: Text(
                          '${run.outOfRangeItemsCount} out of range',
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            if (run.description != null &&
                run.description!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(run.description!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: LinearProgressIndicator(
                    value: progressRatio,
                    minHeight: 10,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${run.resolvedRequiredItemsCount} / '
                  '${run.requiredItemsCount} required',
                  key: const Key('run_detail_progress_text'),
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
                  'Business day ${run.scheduledDate}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(
                  run.dueAtUtc == null
                      ? 'No deadline'
                      : 'Due ${formatUtcClock(run.dueAtUtc!)}',
                  style: theme.textTheme.bodySmall,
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
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAuditLogPanel(ThemeData theme) {
    return Card(
      key: const Key('item_audit_log_panel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('item_audit_log_toggle'),
            borderRadius: BorderRadius.circular(12),
            onTap: _toggleAuditLog,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 14,
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.history_edu),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Item Audit Log',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (_auditEvents.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Chip(
                          label: Text('${_auditEvents.length}'),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    Icon(
                      _auditLogExpanded ? Icons.expand_less : Icons.expand_more,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_auditLogExpanded) ...<Widget>[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: _auditLogLoading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  : _auditLogError != null
                      ? Text(
                          _auditLogError!,
                          style: TextStyle(color: theme.colorScheme.error),
                        )
                      : _auditEvents.isEmpty
                          ? Text(
                              'No audit events recorded for this Checklist '
                              'Run yet.',
                              style: theme.textTheme.bodyMedium,
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: _auditEvents
                                  .map(
                                    (event) => _AuditEventRow(event: event),
                                  )
                                  .toList(growable: false),
                            ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Interactive card for a single snapshotted [ChecklistRunItem] with
/// glove-friendly (`>= 56px`) controls, bounds display, prominent out-of-range
/// warning highlights, attribution captions, and an optional [attachmentSlot]
/// for multi-photo galleries.
class ChecklistRunItemCard extends StatefulWidget {
  const ChecklistRunItemCard({
    required this.item,
    required this.isLocked,
    required this.isSaving,
    required this.onCheck,
    required this.onMeasure,
    required this.onUncheck,
    required this.onMarkNa,
    required this.onEditNote,
    this.inlineError,
    this.attachmentSlot,
    super.key,
  });

  final ChecklistRunItem item;
  final bool isLocked;
  final bool isSaving;
  final VoidCallback onCheck;
  final ValueChanged<double> onMeasure;
  final VoidCallback onUncheck;
  final VoidCallback onMarkNa;
  final VoidCallback onEditNote;
  final String? inlineError;
  final Widget? attachmentSlot;

  @override
  State<ChecklistRunItemCard> createState() => _ChecklistRunItemCardState();
}

class _ChecklistRunItemCardState extends State<ChecklistRunItemCard> {
  late final TextEditingController _measurementController;
  String? _inputError;

  @override
  void initState() {
    super.initState();
    _measurementController = TextEditingController(
      text: widget.item.measurementValue == null
          ? ''
          : _fmtNum(widget.item.measurementValue!),
    );
  }

  @override
  void didUpdateWidget(covariant ChecklistRunItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.measurementValue != widget.item.measurementValue) {
      final nextText = widget.item.measurementValue == null
          ? ''
          : _fmtNum(widget.item.measurementValue!);
      if (_measurementController.text != nextText) {
        _measurementController.text = nextText;
      }
      _inputError = null;
    }
  }

  @override
  void dispose() {
    _measurementController.dispose();
    super.dispose();
  }

  void _submitMeasurement() {
    final raw = _measurementController.text.trim();
    final parsed = double.tryParse(raw);
    if (parsed == null || !parsed.isFinite) {
      setState(() {
        _inputError = 'Enter a valid numeric reading.';
      });
      return;
    }
    setState(() {
      _inputError = null;
    });
    widget.onMeasure(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final isOutOfRange = item.isOutOfRange;

    return Card(
      key: Key('checklist_run_item_card_${item.id}'),
      color: isOutOfRange
          ? theme.colorScheme.errorContainer.withValues(alpha: 0.35)
          : null,
      shape: isOutOfRange
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: theme.colorScheme.error, width: 2),
            )
          : null,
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      _iconForItemState(item),
                      color: _colorForItemState(theme, item),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        item.label,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    Chip(
                      key: Key('item_state_chip_${item.id}'),
                      label: Text(item.state.displayName),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (!item.isRequired)
                      const Chip(
                        label: Text('Optional'),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (item.photoRequirement != ChecklistPhotoRequirement.none)
                      Chip(
                        label: Text(
                          'Photo: ${item.photoRequirement.displayName}',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    if (isOutOfRange)
                      Chip(
                        key: Key('item_out_of_range_badge_${item.id}'),
                        backgroundColor: theme.colorScheme.error,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: theme.colorScheme.onError,
                        ),
                        label: Text(
                          'OUT OF RANGE',
                          style: TextStyle(
                            color: theme.colorScheme.onError,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            if (item.itemType == ChecklistItemType.measurement) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    'Target: ${_formatMeasurementBounds(item)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (item.measurementValue != null)
                    Text(
                      'Recorded: ${_fmtNum(item.measurementValue!)} '
                              '${item.measurementUnit ?? ''}'
                          .trim(),
                      key: Key('item_recorded_reading_${item.id}'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: isOutOfRange
                            ? theme.colorScheme.error
                            : theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ],
            if (item.naReason != null &&
                item.naReason!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'N/A reason: ${item.naReason}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (item.note != null && item.note!.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                'Note: ${item.note}',
                style: theme.textTheme.bodyMedium,
              ),
            ],
            if (item.updatedByStaffMemberName != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _formatAttribution(item),
                key: Key('item_attribution_${item.id}'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (widget.attachmentSlot != null) ...<Widget>[
              const SizedBox(height: 12),
              widget.attachmentSlot!,
            ],
            if (widget.inlineError != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                key: Key('item_inline_error_${item.id}'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  widget.inlineError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (!widget.isLocked) ...<Widget>[
              const SizedBox(height: 14),
              if (item.itemType == ChecklistItemType.measurement) ...<Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: Key('item_measure_field_${item.id}'),
                        controller: _measurementController,
                        enabled: !widget.isSaving,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Reading',
                          suffixText: item.measurementUnit,
                          errorText: _inputError,
                          border: const OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _submitMeasurement(),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      height: 56,
                      child: FilledButton.icon(
                        key: Key('item_measure_save_button_${item.id}'),
                        onPressed: widget.isSaving ? null : _submitMeasurement,
                        icon: const Icon(Icons.thermostat),
                        label: const Text('Save Reading'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: <Widget>[
                  if (item.itemType == ChecklistItemType.checkbox &&
                      item.state == ChecklistRunItemState.pending)
                    SizedBox(
                      height: 56,
                      child: FilledButton.icon(
                        key: Key('item_check_button_${item.id}'),
                        onPressed: widget.isSaving ? null : widget.onCheck,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Check'),
                      ),
                    ),
                  if (item.state != ChecklistRunItemState.pending)
                    SizedBox(
                      height: 56,
                      child: OutlinedButton.icon(
                        key: Key('item_uncheck_button_${item.id}'),
                        onPressed: widget.isSaving ? null : widget.onUncheck,
                        icon: const Icon(Icons.undo),
                        label: Text(
                          item.itemType == ChecklistItemType.checkbox
                              ? 'Uncheck'
                              : 'Reset',
                        ),
                      ),
                    ),
                  if (item.state != ChecklistRunItemState.notApplicable)
                    SizedBox(
                      height: 56,
                      child: OutlinedButton.icon(
                        key: Key('item_na_button_${item.id}'),
                        onPressed: widget.isSaving ? null : widget.onMarkNa,
                        icon: const Icon(Icons.block),
                        label: const Text('Mark N/A'),
                      ),
                    ),
                  SizedBox(
                    height: 56,
                    child: OutlinedButton.icon(
                      key: Key('item_note_button_${item.id}'),
                      onPressed: widget.isSaving ? null : widget.onEditNote,
                      icon: const Icon(Icons.note_add_outlined),
                      label: Text(
                        (item.note == null || item.note!.trim().isEmpty)
                            ? 'Add Note'
                            : 'Edit Note',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  IconData _iconForItemState(ChecklistRunItem item) {
    if (item.isOutOfRange) return Icons.warning_amber_rounded;
    return switch (item.state) {
      ChecklistRunItemState.pending => Icons.radio_button_unchecked,
      ChecklistRunItemState.checked => Icons.check_circle,
      ChecklistRunItemState.measured => Icons.check_circle,
      ChecklistRunItemState.notApplicable => Icons.remove_circle_outline,
    };
  }

  Color _colorForItemState(ThemeData theme, ChecklistRunItem item) {
    if (item.isOutOfRange) return theme.colorScheme.error;
    return switch (item.state) {
      ChecklistRunItemState.pending => theme.colorScheme.outline,
      ChecklistRunItemState.checked => theme.colorScheme.primary,
      ChecklistRunItemState.measured => theme.colorScheme.primary,
      ChecklistRunItemState.notApplicable => theme.colorScheme.secondary,
    };
  }

  String _formatAttribution(ChecklistRunItem item) {
    final stationPart = item.updatedAtStationName != null
        ? ' at ${item.updatedAtStationName}'
        : '';
    final timePart = item.updatedAtUtc != null
        ? ' • ${formatUtcClock(item.updatedAtUtc!)}'
        : '';
    return 'Updated by ${item.updatedByStaffMemberName}$stationPart$timePart';
  }
}

class _AuditEventRow extends StatelessWidget {
  const _AuditEventRow({required this.event});

  final ChecklistItemEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stationPart =
        event.stationName != null ? ' • ${event.stationName}' : '';

    return Padding(
      key: Key('audit_event_row_${event.id}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${event.itemLabel} — ${_describeTransition(event)}',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Text(
                formatUtcClock(event.occurredAtUtc),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${event.staffMemberName}$stationPart',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (event.reason != null && event.reason!.isNotEmpty)
            Text(
              'Reason: ${event.reason}',
              style: theme.textTheme.bodySmall,
            ),
          if (event.note != null && event.note!.isNotEmpty)
            Text(
              'Note: ${event.note}',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  String _describeTransition(ChecklistItemEvent event) {
    switch (event.eventType) {
      case ChecklistItemEventType.photoAdded:
        return 'Photo added';
      case ChecklistItemEventType.photoRemoved:
        return 'Photo removed';
      case ChecklistItemEventType.stateChanged:
        final prev = _formatStateAndValue(
          event.previousState,
          event.previousMeasurementValue,
          event.measurementUnit,
        );
        final next = _formatStateAndValue(
          event.newState,
          event.newMeasurementValue,
          event.measurementUnit,
        );
        return '$prev → $next';
    }
  }

  String _formatStateAndValue(
    ChecklistRunItemState? state,
    double? value,
    String? unit,
  ) {
    if (state == null) return 'Unknown';
    if (state == ChecklistRunItemState.measured && value != null) {
      final reading = '${_fmtNum(value)} ${unit ?? ''}'.trim();
      return '${state.displayName} ($reading)';
    }
    return state.displayName;
  }
}

class _MarkNaDialog extends StatefulWidget {
  const _MarkNaDialog({
    required this.itemLabel,
    this.initialReason,
    this.initialNote,
  });

  final String itemLabel;
  final String? initialReason;
  final String? initialNote;

  @override
  State<_MarkNaDialog> createState() => _MarkNaDialogState();
}

class _MarkNaDialogState extends State<_MarkNaDialog> {
  late final TextEditingController _reasonController;
  late final TextEditingController _noteController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reasonController = TextEditingController(text: widget.initialReason ?? '');
    _noteController = TextEditingController(text: widget.initialNote ?? '');
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmedReason = _reasonController.text.trim();
    if (trimmedReason.isEmpty) {
      setState(() {
        _error = 'A reason is required to mark this item N/A.';
      });
      return;
    }
    final trimmedNote = _noteController.text.trim();
    Navigator.of(context).pop(
      (
        reason: trimmedReason,
        note: trimmedNote.isEmpty ? null : trimmedNote,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Mark N/A — ${widget.itemLabel}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_error != null) ...<Widget>[
              Text(
                _error!,
                key: const Key('item_na_error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 10),
            ],
            TextField(
              key: const Key('item_na_reason_field'),
              controller: _reasonController,
              decoration: const InputDecoration(
                labelText: 'Reason (required)',
                hintText: 'Why is this item not applicable?',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('item_na_note_field'),
              controller: _noteController,
              decoration: const InputDecoration(
                labelText: 'Optional note',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('item_na_confirm_button'),
          onPressed: _submit,
          child: const Text('Mark N/A'),
        ),
      ],
    );
  }
}

class _ItemNoteDialog extends StatefulWidget {
  const _ItemNoteDialog({
    required this.itemLabel,
    this.initialNote,
  });

  final String itemLabel;
  final String? initialNote;

  @override
  State<_ItemNoteDialog> createState() => _ItemNoteDialogState();
}

class _ItemNoteDialogState extends State<_ItemNoteDialog> {
  late final TextEditingController _noteController;

  @override
  void initState() {
    super.initState();
    _noteController = TextEditingController(text: widget.initialNote ?? '');
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Note — ${widget.itemLabel}'),
      content: SizedBox(
        width: 440,
        child: TextField(
          key: const Key('item_note_dialog_field'),
          controller: _noteController,
          decoration: const InputDecoration(
            labelText: 'Note (leave blank to clear)',
            border: OutlineInputBorder(),
          ),
          maxLines: 3,
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('item_note_dialog_save'),
          onPressed: () => Navigator.of(context).pop(_noteController.text),
          child: const Text('Save Note'),
        ),
      ],
    );
  }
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

String _fmtNum(double value) {
  return value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();
}
