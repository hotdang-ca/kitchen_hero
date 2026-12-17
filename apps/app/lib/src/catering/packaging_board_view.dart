import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Packaging** board pane shared by individual Packaging sessions
/// and paired Packaging **Stations**.
///
/// Downstream Packaging board tickets replace this widget in place without
/// modifying shell or Station navigation wiring.
class PackagingBoardView extends StatelessWidget {
  const PackagingBoardView({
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
          key: const Key('packaging_board_view'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 28,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Packaging Board',
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  readOnly
                      ? 'Advance Prep (Tomorrow+) and Active Today Pack Lists '
                          'appear here in read-only preview. Verify your PIN '
                          'to pack items, record Variances, or mark a '
                          'Catering Order Packed.'
                      : 'Advance Prep (Tomorrow+) and Active Today Pack Lists, '
                          'Label Instructions, Variances, and Packed '
                          'completions will appear here.',
                  style: theme.textTheme.bodyLarge,
                ),
                if (readOnly && onInteractionBlocked != null) ...<Widget>[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('packaging_board_pin_prompt_button'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(220, 56),
                    ),
                    onPressed: onInteractionBlocked,
                    icon: const Icon(Icons.pin_outlined),
                    label: const Text('Verify PIN to Pack Items'),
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
