import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **History** sub-tab inside `ManagerAdminWorkspace`.
///
/// Hosts filterable historical tables and CSV exports for **Checklist Runs**,
/// **Trips** & mileage, and **Catering Order** fulfillment & **Variances**.
class ManagerHistoryTab extends StatelessWidget {
  const ManagerHistoryTab({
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
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Operations History',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text(
            'Filterable history and CSV exports for Checklists, '
            'Trips & Mileage, and Fulfillment & Variances.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
