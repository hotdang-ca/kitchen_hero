import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Checklists** tab inside the `Manager/Admin` workspace.
///
/// Downstream checklist-run features replace this widget in place without
/// touching the enclosing workspace shell.
class ManagerChecklistsTab extends StatelessWidget {
  const ManagerChecklistsTab({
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
                  Text(
                    'Checklist Runs',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Live scheduled and ad-hoc Checklist Runs across the '
                    'bistro, date browsing, and item audit logs will appear '
                    'here.',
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
