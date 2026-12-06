import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class ServerHealthCard extends StatefulWidget {
  const ServerHealthCard({
    required this.transport,
    super.key,
  });

  final KitchenHeroTransport transport;

  @override
  State<ServerHealthCard> createState() => _ServerHealthCardState();
}

class _ServerHealthCardState extends State<ServerHealthCard> {
  bool _loading = true;
  ReadinessStatus? _readiness;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final readiness = await widget.transport.checkReadiness();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _readiness = readiness;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _readiness = null;
        _errorMessage = error.error.message;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _readiness = null;
        _errorMessage = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Row(
        children: <Widget>[
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 12),
          Expanded(child: Text('Checking server health...')),
        ],
      );
    }

    final readiness = _readiness;
    if (readiness != null && readiness.isReady) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.check_circle,
                color: theme.colorScheme.primary,
                size: 24,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Server Healthy',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                onPressed: _refresh,
                tooltip: 'Refresh status',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            readiness.bistroName,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(readiness.bistroTimezone),
          const Divider(height: 20),
          Text(
            'PostgreSQL: ${readiness.postgres.healthy ? 'Up' : 'Down'}',
          ),
          const SizedBox(height: 4),
          Text(
            'Object Storage: '
            '${readiness.objectStorage.healthy ? 'Up' : 'Down'}',
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(
              Icons.error_outline,
              color: theme.colorScheme.error,
              size: 24,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Server Unreachable',
                style: theme.textTheme.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _errorMessage ?? 'Unable to connect to the Kitchen Hero server.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ],
    );
  }
}
