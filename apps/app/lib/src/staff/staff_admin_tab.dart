import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Staff** tab inside the `Manager/Admin` workspace.
///
/// Downstream Staff Member administration features replace this widget in
/// place without touching the enclosing workspace shell.
class StaffAdminTab extends StatelessWidget {
  const StaffAdminTab({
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
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Staff Members',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      if (!isAdmin)
                        const Chip(
                          label: Text('Read-only'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isAdmin
                        ? 'Create and manage Staff Members, Roles, 4-digit '
                            'PINs, passwords, and active status here.'
                        : 'View bistro Staff Members, assigned Roles, and '
                            'active status in read-only mode.',
                    style: theme.textTheme.bodyMedium,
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
