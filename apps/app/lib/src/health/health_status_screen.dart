import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class HealthStatusScreen extends StatefulWidget {
  const HealthStatusScreen({
    required this.transport,
    super.key,
  });

  final KitchenHeroTransport transport;

  @override
  State<HealthStatusScreen> createState() => _HealthStatusScreenState();
}

class _HealthStatusScreenState extends State<HealthStatusScreen> {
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kitchen Hero'),
        actions: <Widget>[
          IconButton(
            onPressed: _loading ? null : _refresh,
            tooltip: 'Refresh status',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _buildBody(theme),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Checking server health...'),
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
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Server Healthy',
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            readiness.bistroName,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(readiness.bistroTimezone),
          const Divider(height: 24),
          Text(
            'PostgreSQL: ${readiness.postgres.healthy ? 'Up' : 'Down'}',
          ),
          const SizedBox(height: 4),
          Text(
            'Object Storage: '
            '${readiness.objectStorage.healthy ? 'Up' : 'Down'}',
          ),
          const SizedBox(height: 8),
          Text(
            'UTC: ${readiness.timestampUtc.toUtc().toIso8601String()}',
            style: theme.textTheme.bodySmall,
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
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Server Unreachable',
                style: theme.textTheme.headlineSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          _errorMessage ?? 'Unable to connect to the Kitchen Hero server.',
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ],
    );
  }
}
