import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Catalog** tab pane inside `ManagerAdminWorkspace`.
///
/// Downstream Menu Item & Pack Rule catalog tickets replace this widget in
/// place without modifying shell navigation wiring.
class MenuCatalogTab extends StatelessWidget {
  const MenuCatalogTab({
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
      key: const Key('menu_catalog_tab_view'),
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
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.menu_book_outlined,
                        size: 28,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Menu Items & Pack Rules',
                          style: theme.textTheme.headlineSmall,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isAdmin
                        ? 'Manage Menu Items and attach reusable Pack Rules '
                            'for catering preparation and packaging here.'
                        : 'View Menu Items and attached Pack Rules in '
                            'read-only mode here.',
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
