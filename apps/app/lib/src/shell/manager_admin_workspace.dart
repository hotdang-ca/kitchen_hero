import 'package:kitchen_hero_app/src/catering/manager_orders_tab.dart';
import 'package:kitchen_hero_app/src/catering/menu_catalog_tab.dart';
import 'package:kitchen_hero_app/src/checklists/checklist_templates_tab.dart';
import 'package:kitchen_hero_app/src/checklists/manager_checklists_tab.dart';
import 'package:kitchen_hero_app/src/dashboard/manager_dashboard_tab.dart';
import 'package:kitchen_hero_app/src/fleet/manager_fleet_tab.dart';
import 'package:kitchen_hero_app/src/history/manager_history_tab.dart';
import 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart';
import 'package:kitchen_hero_app/src/staff/staff_admin_tab.dart';
import 'package:kitchen_hero_app/src/stations/station_provisioning_view.dart';
import 'package:kitchen_hero_app/src/trips/manager_trips_tab.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

export 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart';

/// Ten-tab `Manager/Admin` workspace inside `AdaptiveShell`.
///
/// Each sub-tab (**Dashboard**, **Orders**, **Catalog**, **Checklists**,
/// **Templates**, **Staff**, **Stations**, **Trips**, **Fleet**, **History**)
/// is backed by its own isolated widget so feature tickets evolve their panes
/// independently without shell wiring conflicts.
class ManagerAdminWorkspace extends StatefulWidget {
  const ManagerAdminWorkspace({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<ManagerAdminWorkspace> createState() => _ManagerAdminWorkspaceState();
}

class _ManagerAdminWorkspaceState extends State<ManagerAdminWorkspace>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: ManagerAdminTab.values.length,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _selectTab(ManagerAdminTab tab) {
    if (_tabController.index != tab.index) {
      _tabController.animateTo(tab.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleNames =
        widget.staffMember.roles.map((r) => r.displayName).join(', ');
    final stationsReadOnly = !widget.staffMember.hasRole(StaffRole.admin);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Material(
          color: theme.colorScheme.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Manager/Admin Workspace',
                      style: theme.textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Signed in as ${widget.staffMember.displayName} '
                      '($roleNames)',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: const <Widget>[
                  Tab(
                    key: Key('manager_admin_tab_dashboard'),
                    text: 'Dashboard',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_orders'),
                    text: 'Orders',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_catalog'),
                    text: 'Catalog',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_checklists'),
                    text: 'Checklists',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_templates'),
                    text: 'Templates',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_staff'),
                    text: 'Staff',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_stations'),
                    text: 'Stations',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_trips'),
                    text: 'Trips',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_fleet'),
                    text: 'Fleet',
                  ),
                  Tab(
                    key: Key('manager_admin_tab_history'),
                    text: 'History',
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              ManagerDashboardTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
                onSelectTab: _selectTab,
              ),
              ManagerOrdersTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              MenuCatalogTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              ManagerChecklistsTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
              ),
              ChecklistTemplatesTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              StaffAdminTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              StationProvisioningView(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
                readOnly: stationsReadOnly,
              ),
              ManagerTripsTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              ManagerFleetTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
              ManagerHistoryTab(
                transport: widget.transport,
                accessToken: widget.accessToken,
                staffMember: widget.staffMember,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
