import 'package:kitchen_hero_app/src/alerts/in_app_alert_banner_stack.dart';
import 'package:kitchen_hero_app/src/alerts/in_app_alert_controller.dart';
import 'package:kitchen_hero_app/src/driver/driver_workspace.dart';
import 'package:kitchen_hero_app/src/offline/offline_sync_status_indicator.dart';
import 'package:kitchen_hero_app/src/realtime/connection_status_indicator.dart';
import 'package:kitchen_hero_app/src/shell/manager_admin_workspace.dart';
import 'package:kitchen_hero_app/src/shell/operational_tabbed_workspace.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Responsive viewport breakpoints for Kitchen Hero adaptive navigation.
abstract final class AdaptiveBreakpoints {
  static const double tabletMinWidth = 600;
  static const double webMinWidth = 1024;
}

/// Role-gated adaptive navigation shell supporting Web (persistent sidebar),
/// Tablet (navigation rail + top bar with large glove-friendly touch targets),
/// and Mobile (bottom navigation) with seamless multi-role view switching.
class AdaptiveShell extends StatefulWidget {
  const AdaptiveShell({
    required this.staffMember,
    required this.onSignOut,
    required this.transport,
    required this.accessToken,
    super.key,
  });

  final StaffMemberProfile staffMember;
  final Future<void> Function() onSignOut;
  final KitchenHeroTransport transport;
  final String accessToken;

  @override
  State<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends State<AdaptiveShell> {
  OperationalSection? _selectedSection;

  @override
  Widget build(BuildContext context) {
    final sections = widget.staffMember.accessibleSections;
    if (sections.isEmpty) {
      return _NoRolesScaffold(
        staffMember: widget.staffMember,
        onSignOut: widget.onSignOut,
      );
    }

    final activeSection = sections.contains(_selectedSection)
        ? _selectedSection!
        : sections.first;
    final activeIndex = sections.indexOf(activeSection);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width >= AdaptiveBreakpoints.webMinWidth) {
          return _buildWebLayout(
            context,
            sections: sections,
            activeSection: activeSection,
          );
        }
        if (width >= AdaptiveBreakpoints.tabletMinWidth) {
          return _buildTabletLayout(
            context,
            sections: sections,
            activeSection: activeSection,
            activeIndex: activeIndex,
          );
        }
        return _buildMobileLayout(
          context,
          sections: sections,
          activeSection: activeSection,
          activeIndex: activeIndex,
        );
      },
    );
  }

  Widget _buildWebLayout(
    BuildContext context, {
    required List<OperationalSection> sections,
    required OperationalSection activeSection,
  }) {
    final theme = Theme.of(context);
    final activeIndex = sections.indexOf(activeSection);
    return Scaffold(
      body: Row(
        children: <Widget>[
          SizedBox(
            width: 268,
            child: NavigationDrawer(
              selectedIndex: activeIndex,
              onDestinationSelected: (index) => _selectSection(sections[index]),
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Kitchen Hero',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const ConnectionStatusIndicator(),
                      const SizedBox(height: 8),
                      const OfflineSyncStatusIndicator(),
                      const SizedBox(height: 10),
                      Text(
                        widget.staffMember.displayName,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: widget.staffMember.roles
                            .map(
                              (role) => Chip(
                                label: Text(role.displayName),
                                visualDensity: VisualDensity.compact,
                              ),
                            )
                            .toList(growable: false),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 16),
                ...sections.map(
                  (section) => NavigationDrawerDestination(
                    icon: Icon(_iconForSection(section)),
                    label: Text(section.label),
                  ),
                ),
                const Divider(height: 24),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: AudibleChimeToggleButton(),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    key: const Key('sign_out_button'),
                    onPressed: widget.onSignOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign Out'),
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _buildSectionWithAlerts(activeSection)),
        ],
      ),
    );
  }

  Widget _buildTabletLayout(
    BuildContext context, {
    required List<OperationalSection> sections,
    required OperationalSection activeSection,
    required int activeIndex,
  }) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        title: Text('Kitchen Hero — ${activeSection.label}'),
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
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: Text(
                widget.staffMember.displayName,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
          IconButton(
            key: const Key('sign_out_button'),
            tooltip: 'Sign Out',
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Row(
        children: <Widget>[
          if (sections.length >= 2)
            NavigationRail(
              minWidth: 96,
              selectedIndex: activeIndex,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (index) => _selectSection(sections[index]),
              destinations: sections
                  .map(
                    (section) => NavigationRailDestination(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      icon: Icon(_iconForSection(section), size: 28),
                      label: Text(section.label),
                    ),
                  )
                  .toList(growable: false),
            )
          else
            Container(
              width: 96,
              color: theme.colorScheme.surfaceContainerLow,
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Column(
                children: <Widget>[
                  Icon(
                    _iconForSection(activeSection),
                    size: 28,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    activeSection.label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelLarge,
                  ),
                ],
              ),
            ),
          const VerticalDivider(width: 1),
          Expanded(
            child: _buildSectionWithAlerts(
              activeSection,
              gloveFriendly: true,
              showTopOfflineIndicator: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(
    BuildContext context, {
    required List<OperationalSection> sections,
    required OperationalSection activeSection,
    required int activeIndex,
  }) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(activeSection.label),
        actions: <Widget>[
          const AudibleChimeToggleButton(compact: true),
          const Center(
            child: Padding(
              padding: EdgeInsets.only(right: 4),
              child: ConnectionStatusIndicator(compact: true),
            ),
          ),
          IconButton(
            key: const Key('sign_out_button'),
            tooltip: 'Sign Out',
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _buildSectionWithAlerts(
        activeSection,
        showTopOfflineIndicator: true,
      ),
      bottomNavigationBar: sections.length >= 2
          ? NavigationBar(
              selectedIndex: activeIndex,
              onDestinationSelected: (index) => _selectSection(sections[index]),
              destinations: sections
                  .map(
                    (section) => NavigationDestination(
                      icon: Icon(_iconForSection(section)),
                      label: section.label,
                    ),
                  )
                  .toList(growable: false),
            )
          : BottomAppBar(
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      _iconForSection(activeSection),
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      activeSection.label,
                      style: theme.textTheme.labelLarge,
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildSectionWithAlerts(
    OperationalSection section, {
    bool gloveFriendly = false,
    bool showTopOfflineIndicator = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showTopOfflineIndicator)
          OfflineSyncStatusBanner(gloveFriendly: gloveFriendly),
        InAppAlertBannerStack(gloveFriendly: gloveFriendly),
        Expanded(child: _buildSectionContent(section)),
      ],
    );
  }

  Widget _buildSectionContent(OperationalSection section) {
    return switch (section) {
      OperationalSection.managerAdmin => ManagerAdminWorkspace(
          transport: widget.transport,
          accessToken: widget.accessToken,
          staffMember: widget.staffMember,
        ),
      OperationalSection.kitchen => KitchenWorkspace(
          transport: widget.transport,
          accessToken: widget.accessToken,
        ),
      OperationalSection.packaging => PackagingWorkspace(
          transport: widget.transport,
          accessToken: widget.accessToken,
        ),
      OperationalSection.driver => DriverWorkspace(
          transport: widget.transport,
          accessToken: widget.accessToken,
          staffMember: widget.staffMember,
        ),
    };
  }

  void _selectSection(OperationalSection section) {
    setState(() {
      _selectedSection = section;
    });
    InAppAlertScope.maybeOf(context)?.setActiveAudience(
      AlertWorkspaceAudience.fromSection(section),
      currentStaffMemberId: widget.staffMember.id,
    );
  }

  IconData _iconForSection(OperationalSection section) {
    return switch (section) {
      OperationalSection.kitchen => Icons.restaurant,
      OperationalSection.packaging => Icons.inventory_2_outlined,
      OperationalSection.driver => Icons.local_shipping_outlined,
      OperationalSection.managerAdmin => Icons.admin_panel_settings_outlined,
    };
  }
}

class _NoRolesScaffold extends StatelessWidget {
  const _NoRolesScaffold({
    required this.staffMember,
    required this.onSignOut,
  });

  final StaffMemberProfile staffMember;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kitchen Hero'),
        actions: <Widget>[
          const Center(
            child: Padding(
              padding: EdgeInsets.only(right: 4),
              child: ConnectionStatusIndicator(compact: true),
            ),
          ),
          IconButton(
            key: const Key('sign_out_button'),
            tooltip: 'Sign Out',
            onPressed: onSignOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No operational Roles are currently assigned to '
            '${staffMember.displayName}. Please contact an Admin.',
          ),
        ),
      ),
    );
  }
}
