import 'package:kitchen_hero_app/src/shell/manager_admin_tab.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Dashboard** sub-tab inside `ManagerAdminWorkspace`.
///
/// Serves as the default landing tab for **Managers** and **Admins** and
/// exposes [onSelectTab] so Dashboard quick-jump links navigate cleanly across
/// sibling workspace tabs.
class ManagerDashboardTab extends StatelessWidget {
  const ManagerDashboardTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    required this.onSelectTab,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;
  final ValueChanged<ManagerAdminTab> onSelectTab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Operations Dashboard',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            "Live overview of today's Checklist Runs, Catering Orders, "
            'Vehicles, Trips, Variances, and Condition Reports.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: <Widget>[
              OutlinedButton.icon(
                key: const Key('dashboard_jump_checklists'),
                onPressed: () => onSelectTab(ManagerAdminTab.checklists),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Open Checklists'),
              ),
              OutlinedButton.icon(
                key: const Key('dashboard_jump_orders'),
                onPressed: () => onSelectTab(ManagerAdminTab.orders),
                icon: const Icon(Icons.restaurant_menu_outlined),
                label: const Text('Open Orders'),
              ),
              OutlinedButton.icon(
                key: const Key('dashboard_jump_trips'),
                onPressed: () => onSelectTab(ManagerAdminTab.trips),
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('Open Trips'),
              ),
              OutlinedButton.icon(
                key: const Key('dashboard_jump_fleet'),
                onPressed: () => onSelectTab(ManagerAdminTab.fleet),
                icon: const Icon(Icons.directions_car_outlined),
                label: const Text('Open Fleet'),
              ),
              OutlinedButton.icon(
                key: const Key('dashboard_jump_history'),
                onPressed: () => onSelectTab(ManagerAdminTab.history),
                icon: const Icon(Icons.history_outlined),
                label: const Text('Open History'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
