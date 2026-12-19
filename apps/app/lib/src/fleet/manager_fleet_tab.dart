import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Fleet** tab pane inside `ManagerAdminWorkspace` for **Vehicle**
/// administration (`Admin` write, `Manager` read-only) and **Condition Report**
/// triage and resolution.
class ManagerFleetTab extends StatelessWidget {
  const ManagerFleetTab({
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
    final isAdmin = staffMember.hasRole(StaffRole.admin);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Fleet & Condition Reports',
                    style: theme.textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isAdmin
                        ? 'Bistro Vehicles, odometer status, and Vehicle '
                            'Condition Reports with safety lockout controls '
                            'will appear here.'
                        : 'Read-only Vehicle status and Vehicle Condition '
                            'Report resolution tools will appear here.',
                    style: theme.textTheme.bodyLarge,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
