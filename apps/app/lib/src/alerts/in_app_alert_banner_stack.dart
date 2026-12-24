import 'dart:async';

import 'package:kitchen_hero_app/src/alerts/in_app_alert_controller.dart';
import 'package:material_ui/material_ui.dart';

/// Ephemeral, capped, dismissible stack of real-time operational alert banners
/// rendered at the top of the active workspace without obscuring primary
/// operational controls.
class InAppAlertBannerStack extends StatelessWidget {
  const InAppAlertBannerStack({
    this.gloveFriendly = false,
    super.key,
  });

  final bool gloveFriendly;

  @override
  Widget build(BuildContext context) {
    final controller = InAppAlertScope.maybeOf(context);
    if (controller == null || controller.activeAlerts.isEmpty) {
      return const SizedBox.shrink();
    }

    final alerts = controller.activeAlerts;
    final theme = Theme.of(context);

    return Material(
      key: const Key('in_app_alert_banner_stack'),
      color: theme.colorScheme.surfaceContainerLow,
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (var i = 0; i < alerts.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 4),
              _AlertBannerCard(
                alert: alerts[i],
                onDismiss: () => controller.dismissAlert(alerts[i].id),
              ),
            ],
            if (alerts.length > 1)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('dismiss_all_alert_banners_button'),
                  style: gloveFriendly
                      ? TextButton.styleFrom(
                          minimumSize: const Size(88, 56),
                        )
                      : TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                  onPressed: controller.dismissAll,
                  child: const Text('Dismiss All'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AlertBannerCard extends StatelessWidget {
  const _AlertBannerCard({
    required this.alert,
    required this.onDismiss,
  });

  final InAppAlert alert;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final (
      Color backgroundColor,
      Color foregroundColor,
      IconData icon,
    ) = switch (alert.severity) {
      InAppAlertSeverity.urgent => (
          colors.errorContainer,
          colors.onErrorContainer,
          Icons.warning_amber_rounded,
        ),
      InAppAlertSeverity.warning => (
          colors.tertiaryContainer,
          colors.onTertiaryContainer,
          Icons.notification_important_outlined,
        ),
      InAppAlertSeverity.info => (
          colors.primaryContainer,
          colors.onPrimaryContainer,
          Icons.notifications_active_outlined,
        ),
    };

    return Material(
      key: Key('in_app_alert_banner_${alert.id}'),
      color: backgroundColor,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: <Widget>[
            Icon(icon, color: foregroundColor, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    alert.title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: foregroundColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    alert.message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foregroundColor,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('dismiss_alert_banner_${alert.id}'),
              tooltip: 'Dismiss alert',
              color: foregroundColor,
              constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
              onPressed: onDismiss,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}

/// Device-local audible chime toggle placed in the app shell (Web sidebar,
/// Tablet/Mobile AppBar, and Station AppBar).
class AudibleChimeToggleButton extends StatelessWidget {
  const AudibleChimeToggleButton({
    this.compact = false,
    this.gloveFriendly = false,
    super.key,
  });

  final bool compact;
  final bool gloveFriendly;

  @override
  Widget build(BuildContext context) {
    final controller = InAppAlertScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();

    final enabled = controller.chimeEnabled;
    final label = enabled ? 'Chime ON' : 'Chime OFF';
    final icon =
        enabled ? Icons.notifications_active : Icons.notifications_off_outlined;

    if (compact) {
      return IconButton(
        key: const Key('audible_chime_toggle_button'),
        tooltip: label,
        constraints: gloveFriendly
            ? const BoxConstraints(minWidth: 56, minHeight: 56)
            : null,
        onPressed: () => unawaited(controller.toggleChime()),
        icon: Icon(icon),
      );
    }

    return OutlinedButton.icon(
      key: const Key('audible_chime_toggle_button'),
      style: gloveFriendly
          ? OutlinedButton.styleFrom(
              minimumSize: const Size(56, 56),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            )
          : null,
      onPressed: () => unawaited(controller.toggleChime()),
      icon: Icon(icon),
      label: Text(label),
    );
  }
}
