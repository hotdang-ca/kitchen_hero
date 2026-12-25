import 'dart:async';

import 'package:flutter/services.dart';
import 'package:kitchen_hero_app/src/alerts/in_app_alert_banner_stack.dart';
import 'package:kitchen_hero_app/src/catering/kitchen_catering_queue_view.dart';
import 'package:kitchen_hero_app/src/catering/packaging_board_view.dart';
import 'package:kitchen_hero_app/src/checklists/checklists_board_view.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/offline/offline_sync_status_indicator.dart';
import 'package:kitchen_hero_app/src/offline/offline_write_queue_controller.dart';
import 'package:kitchen_hero_app/src/realtime/connection_status_indicator.dart';
import 'package:kitchen_hero_app/src/stations/station_acting_controller.dart';
import 'package:kitchen_hero_app/src/stations/station_pin_pad.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared-tablet shell for a paired Station. Displays large tappable Staff
/// Member avatars and a 4-digit PIN pad in neutral mode, and once verified
/// displays a prominent `"Acting as: [Name]"` banner with a one-tap
/// `"Done / Switch"` button and automatic idle timeout clearing.
class StationShell extends StatefulWidget {
  const StationShell({
    required this.stationSession,
    required this.transport,
    required this.onRefreshStatus,
    super.key,
  });

  final StationSession stationSession;
  final KitchenHeroTransport transport;
  final Future<void> Function() onRefreshStatus;

  @override
  State<StationShell> createState() => _StationShellState();
}

class _StationShellState extends State<StationShell>
    with SingleTickerProviderStateMixin {
  late final StationActingController _actingController;
  late final TabController _tabController;

  List<StationStaffMember> _roster = const <StationStaffMember>[];
  bool _isLoadingRoster = true;
  String? _rosterError;

  StationStaffMember? _selectedStaffMember;
  String _enteredPin = '';
  bool _isVerifyingPin = false;
  String? _pinError;

  StationSummary get _station => widget.stationSession.station;

  @override
  void initState() {
    super.initState();
    _actingController = StationActingController(
      idleTimeout: Duration(seconds: _station.idleTimeoutSeconds),
    );
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_handleTabChanged);
    HardwareKeyboard.instance.addHandler(_handleHardwareKeyEvent);
    _loadRoster();
  }

  void _handleTabChanged() {
    if (!mounted || _tabController.indexIsChanging) return;
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant StationShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _actingController.updateIdleTimeout(
      Duration(seconds: _station.idleTimeoutSeconds),
    );
    if (oldWidget.stationSession.deviceToken !=
            widget.stationSession.deviceToken ||
        oldWidget.stationSession.station.id !=
            widget.stationSession.station.id) {
      _actingController.clearActingSession();
      _resetPinEntryState();
      _tabController.index = 0;
      _loadRoster();
    } else if (oldWidget.stationSession.station.defaultView !=
        widget.stationSession.station.defaultView) {
      _tabController.index = 0;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKeyEvent);
    _tabController
      ..removeListener(_handleTabChanged)
      ..dispose();
    _actingController.dispose();
    super.dispose();
  }

  bool _handleHardwareKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (_actingController.isActing) {
        _actingController.recordInteraction();
      }
    }
    return false;
  }

  Future<void> _loadRoster() async {
    setState(() {
      _isLoadingRoster = true;
      _rosterError = null;
    });

    try {
      final members = await widget.transport.fetchStationRoster(
        deviceToken: widget.stationSession.deviceToken,
      );
      if (!mounted) return;
      setState(() {
        _roster = members;
        _isLoadingRoster = false;
        _rosterError = null;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      if (_isTerminalStationError(error.error.code)) {
        await widget.onRefreshStatus();
        return;
      }
      setState(() {
        _isLoadingRoster = false;
        _rosterError = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _isLoadingRoster = false;
        _rosterError =
            'Unable to load Staff Members for this Station. Please retry.';
      });
    }
  }

  Future<void> _handleRefreshAll() async {
    await widget.onRefreshStatus();
    if (!mounted) return;
    await _loadRoster();
  }

  void _resetPinEntryState({StationStaffMember? selected}) {
    _selectedStaffMember = selected;
    _enteredPin = '';
    _pinError = null;
    _isVerifyingPin = false;
  }

  void _selectStaffMember(StationStaffMember member) {
    setState(() => _resetPinEntryState(selected: member));
  }

  void _cancelPinEntry() {
    setState(_resetPinEntryState);
  }

  void _onDigitPressed(String digit) {
    if (_isVerifyingPin || _enteredPin.length >= staffPinLength) return;
    final nextPin = '$_enteredPin$digit';
    setState(() {
      _enteredPin = nextPin;
      _pinError = null;
    });
    if (nextPin.length == staffPinLength) {
      _submitPin(nextPin);
    }
  }

  void _onBackspacePressed() {
    if (_isVerifyingPin || _enteredPin.isEmpty) return;
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _pinError = null;
    });
  }

  void _onClearPressed() {
    if (_isVerifyingPin) return;
    setState(() {
      _enteredPin = '';
      _pinError = null;
    });
  }

  Future<void> _submitPin(String pin) async {
    final selected = _selectedStaffMember;
    if (selected == null) return;

    setState(() {
      _isVerifyingPin = true;
      _pinError = null;
    });

    try {
      final actingSession = await widget.transport.verifyStationPin(
        deviceToken: widget.stationSession.deviceToken,
        request: VerifyStationPinRequest(
          staffMemberId: selected.id,
          pin: pin,
        ),
      );
      if (!mounted) return;
      setState(_resetPinEntryState);
      _actingController.startActingSession(actingSession);
      final queue = OfflineWriteQueueScope.maybeOf(context);
      if (queue != null) {
        unawaited(
          queue.registerStationActingToken(
            staffMemberId: selected.id,
            actingToken: actingSession.actingToken,
          ),
        );
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      if (_isTerminalStationError(error.error.code)) {
        await widget.onRefreshStatus();
        return;
      }
      if (error.error.code == ApiErrorCodes.staffDeactivated) {
        setState(() {
          _enteredPin = '';
          _isVerifyingPin = false;
          _pinError = error.error.message;
        });
        await _loadRoster();
        return;
      }
      setState(() {
        _enteredPin = '';
        _isVerifyingPin = false;
        _pinError = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _enteredPin = '';
        _isVerifyingPin = false;
        _pinError = 'Unable to verify PIN right now. Please try again.';
      });
    }
  }

  bool _isTerminalStationError(String code) {
    return code == ApiErrorCodes.tokenRevoked ||
        code == ApiErrorCodes.unauthenticated;
  }

  Future<void> _promptPinForStationAction() async {
    if (!mounted) return;
    final selected = await showDialog<StationStaffMember>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          key: const Key('station_pin_prompt_dialog'),
          title: const Text('Verify Staff Member PIN'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Select your avatar and enter your 4-digit PIN to record '
                    'work at ${_station.name}.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  if (_roster.isEmpty)
                    const Text(
                      'No PIN-enabled Staff Members are available for this '
                      'Station yet.',
                    )
                  else
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: _roster.map((member) {
                        return SizedBox(
                          width: 140,
                          child: Card(
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: Key('station_prompt_avatar_${member.id}'),
                              onTap: () =>
                                  Navigator.of(dialogContext).pop(member),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: 112,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: <Widget>[
                                      CircleAvatar(
                                        radius: 24,
                                        backgroundColor:
                                            theme.colorScheme.primaryContainer,
                                        foregroundColor: theme
                                            .colorScheme.onPrimaryContainer,
                                        child: Text(
                                          member.initials,
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        member.displayName,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(growable: false),
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
    if (selected != null && mounted) {
      _selectStaffMember(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final viewIcon = switch (_station.defaultView) {
      StationDefaultView.kitchen => Icons.restaurant,
      StationDefaultView.packaging => Icons.inventory_2_outlined,
    };

    return StationActingScope(
      controller: _actingController,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _actingController.recordInteraction(),
        onPointerMove: (_) => _actingController.recordInteraction(),
        onPointerSignal: (_) => _actingController.recordInteraction(),
        child: ListenableBuilder(
          listenable: _actingController,
          builder: (context, _) {
            final actingSession = _actingController.actingSession;

            return Scaffold(
              appBar: AppBar(
                toolbarHeight: 68,
                title: Row(
                  children: <Widget>[
                    Icon(viewIcon, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _station.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                actions: <Widget>[
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Center(
                      child: AudibleChimeToggleButton(gloveFriendly: true),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Center(child: ConnectionStatusIndicator()),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Chip(
                      label: Text('${_station.defaultView.displayName} View'),
                    ),
                  ),
                  IconButton(
                    key: const Key('station_refresh_button'),
                    tooltip: 'Verify Station Status',
                    iconSize: 28,
                    constraints:
                        const BoxConstraints(minWidth: 56, minHeight: 56),
                    onPressed: _handleRefreshAll,
                    icon: const Icon(Icons.sync),
                  ),
                ],
              ),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const OfflineSyncStatusBanner(gloveFriendly: true),
                  const InAppAlertBannerStack(gloveFriendly: true),
                  Expanded(
                    child: actingSession != null
                        ? _buildActingWorkspace(
                            context,
                            actingSession,
                            viewIcon,
                          )
                        : (_selectedStaffMember != null
                            ? StationPinPad(
                                staffMember: _selectedStaffMember!,
                                enteredLength: _enteredPin.length,
                                isSubmitting: _isVerifyingPin,
                                errorMessage: _pinError,
                                onDigitPressed: _onDigitPressed,
                                onBackspacePressed: _onBackspacePressed,
                                onClearPressed: _onClearPressed,
                                onBackPressed: _cancelPinEntry,
                              )
                            : _buildNeutralRosterView(context, viewIcon)),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildActingWorkspace(
    BuildContext context,
    StationActingSession actingSession,
    IconData viewIcon,
  ) {
    final theme = Theme.of(context);
    final staffMember = actingSession.staffMember;
    final roleSummary = staffMember.roleSummary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Material(
          key: const Key('acting_staff_banner'),
          color: theme.colorScheme.primaryContainer,
          elevation: 2,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12,
              spacing: 16,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: theme.colorScheme.onPrimary,
                      child: Text(
                        staffMember.initials,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.onPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'Acting as: ${staffMember.displayName}',
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: theme.colorScheme.onPrimaryContainer,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (roleSummary.isNotEmpty)
                          Text(
                            roleSummary,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                FilledButton.icon(
                  key: const Key('station_done_switch_button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(180, 56),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 14,
                    ),
                  ),
                  onPressed: _actingController.clearActingSession,
                  icon: const Icon(Icons.swap_horiz, size: 24),
                  label: const Text('Done / Switch'),
                ),
              ],
            ),
          ),
        ),
        Material(
          color: theme.colorScheme.surface,
          child: _buildStationTabBar(),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: _buildActingTabViews(actingSession),
          ),
        ),
      ],
    );
  }

  List<_StationTabDescriptor> _stationTabs() {
    void onBlocked() => unawaited(_promptPinForStationAction());
    final checklistsTab = _StationTabDescriptor(
      key: switch (_station.defaultView) {
        StationDefaultView.kitchen =>
          const Key('station_kitchen_tab_checklists'),
        StationDefaultView.packaging =>
          const Key('station_packaging_tab_checklists'),
      },
      label: 'Checklists',
      buildActing: (actingSession) => ChecklistsBoardView(
        transport: widget.transport,
        authToken: widget.stationSession.deviceToken,
        actingStaffToken: actingSession.actingToken,
        headerTitle: '${_station.defaultView.displayName} Station Workspace',
        footer: MediaUploadPreviewCard(
          transport: widget.transport,
          authToken: widget.stationSession.deviceToken,
          actingStaffToken: actingSession.actingToken,
        ),
      ),
      buildNeutral: () => ChecklistsBoardView(
        transport: widget.transport,
        authToken: widget.stationSession.deviceToken,
        headerTitle: "Today's Checklist Runs (Read-Only Preview)",
        readOnly: true,
        shrinkWrap: true,
        onInteractionBlocked: onBlocked,
      ),
    );

    return switch (_station.defaultView) {
      StationDefaultView.kitchen => <_StationTabDescriptor>[
          checklistsTab,
          _StationTabDescriptor(
            key: const Key('station_kitchen_tab_catering_queue'),
            label: 'Catering Queue',
            buildActing: (actingSession) => KitchenCateringQueueView(
              transport: widget.transport,
              authToken: widget.stationSession.deviceToken,
              actingStaffToken: actingSession.actingToken,
            ),
            buildNeutral: () => KitchenCateringQueueView(
              transport: widget.transport,
              authToken: widget.stationSession.deviceToken,
              readOnly: true,
              shrinkWrap: true,
              onInteractionBlocked: onBlocked,
            ),
          ),
        ],
      StationDefaultView.packaging => <_StationTabDescriptor>[
          _StationTabDescriptor(
            key: const Key('station_packaging_tab_packaging'),
            label: 'Packaging',
            buildActing: (actingSession) => PackagingBoardView(
              transport: widget.transport,
              authToken: widget.stationSession.deviceToken,
              actingStaffToken: actingSession.actingToken,
            ),
            buildNeutral: () => PackagingBoardView(
              transport: widget.transport,
              authToken: widget.stationSession.deviceToken,
              readOnly: true,
              shrinkWrap: true,
              onInteractionBlocked: onBlocked,
            ),
          ),
          checklistsTab,
        ],
    };
  }

  Widget _buildStationTabBar() {
    final tabs = _stationTabs();
    return TabBar(
      controller: _tabController,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      tabs: tabs
          .map(
            (tab) => Tab(
              key: tab.key,
              height: 56,
              text: tab.label,
            ),
          )
          .toList(growable: false),
    );
  }

  List<Widget> _buildActingTabViews(StationActingSession actingSession) {
    return _stationTabs()
        .map((tab) => tab.buildActing(actingSession))
        .toList(growable: false);
  }

  Widget _buildNeutralTabPreview() {
    final tabs = _stationTabs();
    return tabs[_tabController.index].buildNeutral();
  }

  Widget _buildNeutralRosterView(BuildContext context, IconData viewIcon) {
    final theme = Theme.of(context);
    final viewDescription = switch (_station.defaultView) {
      StationDefaultView.kitchen =>
        'Shared Kitchen Station ready for Staff Member PIN check-in and '
            'Checklist Runs.',
      StationDefaultView.packaging =>
        'Shared Packaging Station ready for Staff Member PIN check-in, '
            'Pack Lists, and Handoffs.',
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(
                            viewIcon,
                            size: 32,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${_station.defaultView.displayName} Station '
                              'Workspace',
                              style: theme.textTheme.headlineSmall,
                            ),
                          ),
                          Text(
                            'Idle auto-clear: ${_station.idleTimeoutSeconds}s',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        viewDescription,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Select Staff Member',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Tap your avatar and enter your 4-digit PIN to begin.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              if (_isLoadingRoster)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_rosterError != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _rosterError!,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          key: const Key('station_roster_retry_button'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(140, 56),
                          ),
                          onPressed: _loadRoster,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (_roster.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No PIN-enabled Staff Members are available for this '
                      'Station yet.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: _roster
                      .map(
                        (member) => _StaffAvatarTile(
                          member: member,
                          onTap: () => _selectStaffMember(member),
                        ),
                      )
                      .toList(growable: false),
                ),
              const SizedBox(height: 28),
              const Divider(),
              const SizedBox(height: 8),
              _buildStationTabBar(),
              const SizedBox(height: 12),
              _buildNeutralTabPreview(),
            ],
          ),
        ),
      ),
    );
  }
}

class _StationTabDescriptor {
  const _StationTabDescriptor({
    required this.key,
    required this.label,
    required this.buildActing,
    required this.buildNeutral,
  });

  final Key key;
  final String label;
  final Widget Function(StationActingSession actingSession) buildActing;
  final Widget Function() buildNeutral;
}

class _StaffAvatarTile extends StatelessWidget {
  const _StaffAvatarTile({
    required this.member,
    required this.onTap,
  });

  final StationStaffMember member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleSummary = member.roleSummary;

    return SizedBox(
      width: 196,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('station_staff_avatar_${member.id}'),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 160, minHeight: 148),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: theme.colorScheme.primaryContainer,
                    foregroundColor: theme.colorScheme.onPrimaryContainer,
                    child: Text(
                      member.initials,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    member.displayName,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (roleSummary.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      roleSummary,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
