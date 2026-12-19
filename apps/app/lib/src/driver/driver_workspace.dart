import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Driver** workspace mounted inside `AdaptiveShell` for individual
/// `Driver` **Staff Member** sessions.
///
/// Subsequent Sprint 3 tickets evolve assigned **Trips**, ready delivery
/// **Catering Orders**, **Loaded** **Handoff** confirmation, multi-stop
/// **Trip** progression, non-delivery **Trips**, and **Vehicle** **Condition
/// Reports** here without modifying `AdaptiveShell`.
class DriverWorkspace extends StatelessWidget {
  const DriverWorkspace({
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
    final roleNames =
        staffMember.roles.map((role) => role.displayName).join(', ');

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Driver Workspace',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Assigned Trips, ready catering Handoffs, Trip Stops, '
                        'non-delivery outings, and Vehicle Condition Reports '
                        'will appear here.',
                        style: theme.textTheme.bodyLarge,
                      ),
                      const Divider(height: 28),
                      Text(
                        'Signed in as ${staffMember.displayName}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Roles: $roleNames',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              MediaUploadPreviewCard(
                transport: transport,
                authToken: accessToken,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
