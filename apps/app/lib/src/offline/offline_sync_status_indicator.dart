import 'dart:async';

import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_acting_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_pin_pad.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Top-bar wrapper rendering [OfflineSyncStatusIndicator] with consistent
/// padding only when queued mutations or sync conflicts exist.
class OfflineSyncStatusBanner extends StatelessWidget {
  const OfflineSyncStatusBanner({
    this.gloveFriendly = false,
    super.key,
  });

  final bool gloveFriendly;

  @override
  Widget build(BuildContext context) {
    final queue = OfflineWriteQueueScope.maybeOf(context);
    if (queue == null || !queue.hasPendingOrIssues) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: OfflineSyncStatusIndicator(gloveFriendly: gloveFriendly),
      ),
    );
  }
}

/// Tappable shell indicator displaying `"Queued (N pending sync)"`,
/// `"Sync Conflicts (N)"`, or `"Needs PIN re-verification (N)"` whenever
/// offline mutations are waiting or require attention.
class OfflineSyncStatusIndicator extends StatelessWidget {
  const OfflineSyncStatusIndicator({
    this.gloveFriendly = false,
    this.compact = false,
    super.key,
  });

  final bool gloveFriendly;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final controller = OfflineWriteQueueScope.maybeOf(context);
    if (controller == null || !controller.hasPendingOrIssues) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final pinCount = controller.needsPinReverificationCount;
    final conflictCount = controller.conflictCount;
    final pendingCount = controller.pendingCount;

    final Color backgroundColor;
    final Color foregroundColor;
    final IconData icon;
    final String label;

    if (pinCount > 0) {
      backgroundColor = theme.colorScheme.tertiaryContainer;
      foregroundColor = theme.colorScheme.onTertiaryContainer;
      icon = Icons.lock_clock_outlined;
      label =
          compact ? 'PIN ($pinCount)' : 'Needs PIN re-verification ($pinCount)';
    } else if (conflictCount > 0) {
      backgroundColor = theme.colorScheme.errorContainer;
      foregroundColor = theme.colorScheme.onErrorContainer;
      icon = Icons.sync_problem_outlined;
      label = compact
          ? 'Conflicts ($conflictCount)'
          : 'Sync Conflicts ($conflictCount)';
    } else {
      backgroundColor = theme.colorScheme.secondaryContainer;
      foregroundColor = theme.colorScheme.onSecondaryContainer;
      icon = controller.isDraining ? Icons.sync : Icons.cloud_upload_outlined;
      label = compact
          ? 'Queued ($pendingCount)'
          : 'Queued ($pendingCount pending sync)';
    }

    return FilledButton.tonalIcon(
      key: const Key('offline_sync_status_button'),
      style: FilledButton.styleFrom(
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        minimumSize: gloveFriendly
            ? const Size(56, 56)
            : (compact ? const Size(44, 40) : const Size(48, 44)),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 14,
          vertical: gloveFriendly ? 12 : 8,
        ),
      ),
      onPressed: () => unawaited(
        showOfflineSyncQueueDrawer(
          context,
          controller: controller,
          actingController: StationActingScope.maybeOf(context),
        ),
      ),
      icon: Icon(icon, size: gloveFriendly ? 22 : 18),
      label: Text(label),
    );
  }
}

/// Opens the Sync Queue & Conflicts drawer displaying pending mutations,
/// quarantined `4xx` conflicts (with Retry / Discard), and paused **Station**
/// mutations awaiting PIN re-verification.
Future<void> showOfflineSyncQueueDrawer(
  BuildContext context, {
  required OfflineWriteQueueController controller,
  StationActingController? actingController,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      return _OfflineSyncQueueDrawerContent(
        controller: controller,
        actingController: actingController,
      );
    },
  );
}

class _OfflineSyncQueueDrawerContent extends StatelessWidget {
  const _OfflineSyncQueueDrawerContent({
    required this.controller,
    required this.actingController,
  });

  final OfflineWriteQueueController controller;
  final StationActingController? actingController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final allEntries = controller.entries;
        final pinEntries = allEntries
            .where(
              (e) => e.status == OfflineQueueItemStatus.needsPinReverification,
            )
            .toList(growable: false);
        final conflictEntries = allEntries
            .where((e) => e.status == OfflineQueueItemStatus.conflict)
            .toList(growable: false);
        final pendingEntries = allEntries
            .where((e) => e.status == OfflineQueueItemStatus.pending)
            .toList(growable: false);

        // Group PIN-paused entries by actingStaffId so each Staff Member can
        // re-verify once and resume all of their paused offline mutations.
        final pinGroups = <String, List<OfflineMutationEntry>>{};
        for (final entry in pinEntries) {
          final groupKey = entry.actingStaffId ?? 'unknown';
          pinGroups.putIfAbsent(groupKey, () => <OfflineMutationEntry>[]).add(
                entry,
              );
        }

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85,
          ),
          child: Padding(
            key: const Key('offline_sync_queue_drawer'),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Offline Sync Queue',
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${pendingEntries.length} pending · '
                            '${conflictEntries.length} conflicts · '
                            '${pinEntries.length} awaiting PIN',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      key: const Key('offline_sync_now_button'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(128, 56),
                      ),
                      onPressed: controller.isDraining || pendingEntries.isEmpty
                          ? null
                          : () => unawaited(controller.drainPending()),
                      icon: const Icon(Icons.sync),
                      label: Text(
                        controller.isDraining ? 'Syncing...' : 'Sync Now',
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      key: const Key('offline_sync_drawer_close_button'),
                      tooltip: 'Close',
                      constraints: const BoxConstraints(
                        minWidth: 56,
                        minHeight: 56,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (allEntries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Text(
                        'All queued operational mutations are synced.',
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        if (pinGroups.isNotEmpty) ...<Widget>[
                          Text(
                            'Needs PIN re-verification',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.tertiary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...pinGroups.entries.map(
                            (group) => _PinReverificationGroupCard(
                              staffMemberId: group.key,
                              entries: group.value,
                              controller: controller,
                              actingController: actingController,
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (conflictEntries.isNotEmpty) ...<Widget>[
                          Text(
                            'Sync Conflicts (${conflictEntries.length})',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.error,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...conflictEntries.map(
                            (entry) => _ConflictEntryCard(
                              entry: entry,
                              controller: controller,
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (pendingEntries.isNotEmpty) ...<Widget>[
                          Text(
                            'Queued (${pendingEntries.length} pending sync)',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...pendingEntries.map(
                            (entry) => _PendingEntryCard(
                              entry: entry,
                              controller: controller,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PinReverificationGroupCard extends StatelessWidget {
  const _PinReverificationGroupCard({
    required this.staffMemberId,
    required this.entries,
    required this.controller,
    required this.actingController,
  });

  final String staffMemberId;
  final List<OfflineMutationEntry> entries;
  final OfflineWriteQueueController controller;
  final StationActingController? actingController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final displayName = entries.first.actingStaffDisplayName ?? 'Staff Member';
    final errorMessage = entries.first.lastErrorMessage ??
        'Acting PIN session expired offline. Re-enter PIN to resume syncing.';

    return Card(
      key: Key('offline_pin_group_$staffMemberId'),
      color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.45),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '$displayName (${entries.length} paused)',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(errorMessage, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            ...entries.map(
              (entry) => Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• ${entry.summary ?? entry.operationType.displayLabel}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: Key('offline_reverify_pin_$staffMemberId'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(168, 56),
                  ),
                  onPressed: () => unawaited(
                    _openPinReverificationDialog(
                      context,
                      staffMemberId: staffMemberId,
                      displayName: displayName,
                    ),
                  ),
                  icon: const Icon(Icons.pin_outlined),
                  label: const Text('Re-enter PIN'),
                ),
                OutlinedButton.icon(
                  key: Key('offline_discard_pin_group_$staffMemberId'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(128, 56),
                  ),
                  onPressed: () => unawaited(
                    controller.discardPausedEntriesForStaff(staffMemberId),
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Discard'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openPinReverificationDialog(
    BuildContext context, {
    required String staffMemberId,
    required String displayName,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return _OfflinePinReverificationDialog(
          staffMemberId: staffMemberId,
          displayName: displayName,
          controller: controller,
          actingController: actingController,
        );
      },
    );
  }
}

class _OfflinePinReverificationDialog extends StatefulWidget {
  const _OfflinePinReverificationDialog({
    required this.staffMemberId,
    required this.displayName,
    required this.controller,
    required this.actingController,
  });

  final String staffMemberId;
  final String displayName;
  final OfflineWriteQueueController controller;
  final StationActingController? actingController;

  @override
  State<_OfflinePinReverificationDialog> createState() =>
      _OfflinePinReverificationDialogState();
}

class _OfflinePinReverificationDialogState
    extends State<_OfflinePinReverificationDialog> {
  String _enteredPin = '';
  bool _isSubmitting = false;
  String? _errorMessage;

  void _onDigitPressed(String digit) {
    if (_isSubmitting || _enteredPin.length >= staffPinLength) return;
    final next = '$_enteredPin$digit';
    setState(() {
      _enteredPin = next;
      _errorMessage = null;
    });
    if (next.length == staffPinLength) {
      unawaited(_submitPin(next));
    }
  }

  void _onBackspacePressed() {
    if (_isSubmitting || _enteredPin.isEmpty) return;
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _errorMessage = null;
    });
  }

  void _onClearPressed() {
    if (_isSubmitting) return;
    setState(() {
      _enteredPin = '';
      _errorMessage = null;
    });
  }

  Future<void> _submitPin(String pin) async {
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      final session = await widget.controller.reverifyStationPinAndResume(
        staffMemberId: widget.staffMemberId,
        pin: pin,
      );
      widget.actingController?.startActingSession(session);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _enteredPin = '';
        _isSubmitting = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _enteredPin = '';
        _isSubmitting = false;
        _errorMessage = 'Unable to verify PIN right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final staffMember = StationStaffMember(
      id: widget.staffMemberId,
      displayName: widget.displayName,
      roles: const <StaffRole>[],
    );
    return Dialog(
      key: const Key('offline_pin_reverification_dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 680),
        child: StationPinPad(
          staffMember: staffMember,
          enteredLength: _enteredPin.length,
          isSubmitting: _isSubmitting,
          errorMessage: _errorMessage,
          onDigitPressed: _onDigitPressed,
          onBackspacePressed: _onBackspacePressed,
          onClearPressed: _onClearPressed,
          onBackPressed: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}

class _ConflictEntryCard extends StatelessWidget {
  const _ConflictEntryCard({
    required this.entry,
    required this.controller,
  });

  final OfflineMutationEntry entry;
  final OfflineWriteQueueController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusSuffix = entry.lastHttpStatusCode != null
        ? ' (HTTP ${entry.lastHttpStatusCode})'
        : '';
    return Card(
      key: Key('offline_conflict_entry_${entry.idempotencyKey}'),
      color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              entry.summary ?? entry.operationType.displayLabel,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${entry.operationType.displayLabel}$statusSuffix',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (entry.lastErrorMessage != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                entry.lastErrorMessage!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: Key('offline_retry_${entry.idempotencyKey}'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(120, 56),
                  ),
                  onPressed: () => unawaited(
                    controller.retryEntry(entry.idempotencyKey),
                  ),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
                OutlinedButton.icon(
                  key: Key('offline_discard_${entry.idempotencyKey}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(128, 56),
                  ),
                  onPressed: () => unawaited(
                    controller.discardEntry(entry.idempotencyKey),
                  ),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Discard'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingEntryCard extends StatelessWidget {
  const _PendingEntryCard({
    required this.entry,
    required this.controller,
  });

  final OfflineMutationEntry entry;
  final OfflineWriteQueueController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key('offline_pending_entry_${entry.idempotencyKey}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    entry.summary ?? entry.operationType.displayLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    entry.operationType.displayLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            OutlinedButton.icon(
              key: Key('offline_discard_${entry.idempotencyKey}'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(116, 56),
              ),
              onPressed: () => unawaited(
                controller.discardEntry(entry.idempotencyKey),
              ),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Discard'),
            ),
          ],
        ),
      ),
    );
  }
}
