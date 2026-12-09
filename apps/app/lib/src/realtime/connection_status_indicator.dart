import 'package:kitchen_hero_app/src/realtime/realtime_connection_controller.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Displays the live WebSocket connectivity state (`Connected`, `Reconnecting`,
/// `Connecting`, or `Disconnected`) for both individual and Station shells.
class ConnectionStatusIndicator extends StatelessWidget {
  const ConnectionStatusIndicator({
    this.compact = false,
    super.key,
  });

  /// Uses a tighter horizontal padding suited for narrow mobile app bars.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final controller = RealtimeConnectionScope.maybeOf(context);
    if (controller == null) {
      return const SizedBox.shrink();
    }

    final status = controller.status;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final style = switch (status) {
      RealtimeConnectionStatus.connected => (
          icon: Icons.cloud_done_outlined,
          background: colors.primaryContainer,
          foreground: colors.onPrimaryContainer,
          tooltip: 'Live updates connected',
        ),
      RealtimeConnectionStatus.reconnecting => (
          icon: Icons.sync,
          background: colors.tertiaryContainer,
          foreground: colors.onTertiaryContainer,
          tooltip: 'Connection interrupted — reconnecting automatically',
        ),
      RealtimeConnectionStatus.connecting => (
          icon: Icons.cloud_sync_outlined,
          background: colors.secondaryContainer,
          foreground: colors.onSecondaryContainer,
          tooltip: 'Connecting to live updates',
        ),
      RealtimeConnectionStatus.disconnected => (
          icon: Icons.cloud_off_outlined,
          background: colors.errorContainer,
          foreground: colors.onErrorContainer,
          tooltip: controller.lastErrorMessage ?? 'Live updates disconnected',
        ),
    };

    return Tooltip(
      message: style.tooltip,
      child: Semantics(
        label: 'Connection status: ${status.displayName}',
        child: Container(
          key: const Key('connection_status_indicator'),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 12,
            vertical: compact ? 5 : 6,
          ),
          decoration: BoxDecoration(
            color: style.background,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                style.icon,
                size: compact ? 15 : 16,
                color: style.foreground,
              ),
              SizedBox(width: compact ? 4 : 6),
              Text(
                status.displayName,
                style: (compact
                        ? theme.textTheme.labelSmall
                        : theme.textTheme.labelMedium)
                    ?.copyWith(
                  color: style.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
