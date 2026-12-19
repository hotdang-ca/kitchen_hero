import 'package:kitchen_hero_app/src/catering/manager_orders_tab.dart';
import 'package:kitchen_hero_app/src/catering/menu_catalog_tab.dart';
import 'package:kitchen_hero_app/src/checklists/checklist_templates_tab.dart';
import 'package:kitchen_hero_app/src/checklists/manager_checklists_tab.dart';
import 'package:kitchen_hero_app/src/fleet/manager_fleet_tab.dart';
import 'package:kitchen_hero_app/src/staff/staff_admin_tab.dart';
import 'package:kitchen_hero_app/src/stations/station_provisioning_view.dart';
import 'package:kitchen_hero_app/src/trips/manager_trips_tab.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Eight-tab `Manager/Admin` workspace inside `AdaptiveShell`.
///
/// Each sub-tab (**Orders**, **Catalog**, **Checklists**, **Templates**,
/// **Staff**, **Stations**, **Trips**, **Fleet**) is backed by its own isolated
/// widget so feature tickets evolve their panes independently without shell
/// wiring conflicts.
class ManagerAdminWorkspace extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleNames = staffMember.roles.map((r) => r.displayName).join(', ');
    final stationsReadOnly = !staffMember.hasRole(StaffRole.admin);

    return DefaultTabController(
      length: 8,
      child: Column(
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
                        'Signed in as ${staffMember.displayName} ($roleNames)',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                const TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: <Widget>[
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
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: <Widget>[
                ManagerOrdersTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
                MenuCatalogTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
                ManagerChecklistsTab(
                  transport: transport,
                  accessToken: accessToken,
                ),
                ChecklistTemplatesTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
                StaffAdminTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
                StationProvisioningView(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                  readOnly: stationsReadOnly,
                ),
                ManagerTripsTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
                ManagerFleetTab(
                  transport: transport,
                  accessToken: accessToken,
                  staffMember: staffMember,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
