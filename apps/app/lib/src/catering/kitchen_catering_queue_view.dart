import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Catering Queue** pane shared by individual Kitchen sessions and
/// paired Kitchen **Stations**.
///
/// Downstream Kitchen Catering Production Queue tickets replace this widget in
/// place without modifying shell or Station navigation wiring.
class KitchenCateringQueueView extends StatelessWidget {
  const KitchenCateringQueueView({
    required this.transport,
    required this.authToken,
    this.actingStaffToken,
    this.readOnly = false,
    this.shrinkWrap = false,
    this.onInteractionBlocked,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String authToken;
  final String? actingStaffToken;
  final bool readOnly;
  final bool shrinkWrap;
  final VoidCallback? onInteractionBlocked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Card(
          key: const Key('kitchen_catering_queue_view'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.local_fire_department_outlined,
                      size: 28,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Catering Production Queue',
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  readOnly
                      ? 'Upcoming Catering Orders and Cold/Hot target ready '
                          'times appear here in read-only preview. Verify '
                          'your PIN to signal Cold Ready, Hot Ready, or a '
                          'Delay ETA.'
                      : 'Upcoming Catering Orders ordered by Cold and Hot '
                          'target ready times with one-tap readiness and '
                          'Delay ETA signals will appear here.',
                  style: theme.textTheme.bodyLarge,
                ),
                if (readOnly && onInteractionBlocked != null) ...<Widget>[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('kitchen_catering_queue_pin_prompt_button'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(220, 56),
                    ),
                    onPressed: onInteractionBlocked,
                    icon: const Icon(Icons.pin_outlined),
                    label: const Text('Verify PIN to Update Readiness'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    if (shrinkWrap) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: content,
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: content,
    );
  }
}
