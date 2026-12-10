import 'package:kitchen_hero_app/src/checklists/checklists_board_view.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Checklists** tab inside the `Manager/Admin` workspace.
///
/// Renders the live bistro-wide **Checklists** board with date browsing
/// defaulting to Today, status chips, progress indicators, ad-hoc run creation,
/// and live `checklists` WebSocket synchronization.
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
    return ChecklistsBoardView(
      key: const ValueKey<String>('manager_checklists_board'),
      transport: transport,
      authToken: accessToken,
      headerTitle: 'Checklist Runs',
      allowDateNavigation: true,
    );
  }
}
