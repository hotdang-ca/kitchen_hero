import 'package:kitchen_hero_app/src/checklists/checklists_board_view.dart';
import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_app/src/realtime/connection_status_indicator.dart';
import 'package:kitchen_hero_app/src/shell/manager_admin_workspace.dart';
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
          Expanded(
            child: _buildSectionContent(activeSection),
          ),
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
            child: _buildSectionContent(activeSection),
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
      body: _buildSectionContent(activeSection),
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

  Widget _buildSectionContent(OperationalSection section) {
    if (section == OperationalSection.managerAdmin) {
      return ManagerAdminWorkspace(
        transport: widget.transport,
        accessToken: widget.accessToken,
        staffMember: widget.staffMember,
      );
    }
    if (section == OperationalSection.kitchen) {
      return ChecklistsBoardView(
        key: const ValueKey<String>('kitchen_checklists_board'),
        transport: widget.transport,
        authToken: widget.accessToken,
        headerTitle: 'Kitchen Workspace',
        sectionFilterRole: StaffRole.cook,
      );
    }
    if (section == OperationalSection.packaging) {
      return ChecklistsBoardView(
        key: const ValueKey<String>('packaging_checklists_board'),
        transport: widget.transport,
        authToken: widget.accessToken,
        headerTitle: 'Packaging Workspace',
        sectionFilterRole: StaffRole.packager,
      );
    }
    return _OperationalPlaceholderView(
      section: section,
      staffMember: widget.staffMember,
      transport: widget.transport,
      accessToken: widget.accessToken,
    );
  }

  void _selectSection(OperationalSection section) {
    setState(() {
      _selectedSection = section;
    });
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

class _OperationalPlaceholderView extends StatelessWidget {
  const _OperationalPlaceholderView({
    required this.section,
    required this.staffMember,
    required this.transport,
    required this.accessToken,
  });

  final OperationalSection section;
  final StaffMemberProfile staffMember;
  final KitchenHeroTransport transport;
  final String accessToken;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = switch (section) {
      OperationalSection.kitchen =>
        'Kitchen checklists and prep runs will appear here.',
      OperationalSection.packaging =>
        'Catering Pack Lists, labeling, and Handoff confirmation will appear '
            'here.',
      OperationalSection.driver =>
        'Vehicle Trips, Trip Stops, and Condition Reports will appear here.',
      OperationalSection.managerAdmin =>
        'Live bistro operations, Station provisioning, and Staff Member '
            'administration will appear here.',
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${section.label} Workspace',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 12),
                      Text(description, style: theme.textTheme.bodyLarge),
                      const Divider(height: 28),
                      Text(
                        'Signed in as ${staffMember.displayName}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Roles: '
                        '${staffMember.roles.map(
                              (role) => role.displayName,
                            ).join(', ')}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              MediaUploadPreviewCard(
                transport: transport,
                authToken: accessToken,
              ),
            ],
          ),
        ),
      ),
    );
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
