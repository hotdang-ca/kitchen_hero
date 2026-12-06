import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Neutral shared-tablet shell for a paired Station, displaying the Station's
/// configured operational view without any privileged Admin/Manager actions.
class StationShell extends StatelessWidget {
  const StationShell({
    required this.station,
    required this.onRefreshStatus,
    super.key,
  });

  final StationSummary station;
  final Future<void> Function() onRefreshStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewIcon = switch (station.defaultView) {
      StationDefaultView.kitchen => Icons.restaurant,
      StationDefaultView.packaging => Icons.inventory_2_outlined,
    };
    final viewDescription = switch (station.defaultView) {
      StationDefaultView.kitchen =>
        'Shared Kitchen Station ready for Staff Member PIN check-in and '
            'Checklist Runs.',
      StationDefaultView.packaging =>
        'Shared Packaging Station ready for Staff Member PIN check-in, '
            'Pack Lists, and Handoffs.',
    };

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        title: Row(
          children: <Widget>[
            Icon(viewIcon, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                station.name,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Chip(
              label: Text('${station.defaultView.displayName} View'),
            ),
          ),
          IconButton(
            key: const Key('station_refresh_button'),
            tooltip: 'Verify Station Status',
            iconSize: 28,
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            onPressed: onRefreshStatus,
            icon: const Icon(Icons.sync),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          viewIcon,
                          size: 36,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            '${station.defaultView.displayName} Station '
                            'Workspace',
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      viewDescription,
                      style: theme.textTheme.bodyLarge,
                    ),
                    const Divider(height: 32),
                    Text(
                      'Neutral Station Mode — No acting Staff Member selected.',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Idle auto-clear timeout: '
                      '${station.idleTimeoutSeconds}s',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
