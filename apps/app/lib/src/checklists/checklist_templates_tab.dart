import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Templates** tab inside the `Manager/Admin` workspace.
///
/// Downstream checklist-template builder features replace this widget in place
/// without touching the enclosing workspace shell.
class ChecklistTemplatesTab extends StatelessWidget {
  const ChecklistTemplatesTab({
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
                          'Checklist Templates',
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
                        ? 'Create, version, schedule, and archive reusable '
                            'Checklist Templates here.'
                        : 'View active and archived Checklist Templates in '
                            'read-only mode.',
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
