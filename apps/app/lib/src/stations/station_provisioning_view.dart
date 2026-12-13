import 'package:kitchen_hero_app/src/media/media_upload_preview_card.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Stations** tab inside the `Manager/Admin` workspace.
///
/// Renders full Station provisioning actions (create, generate single-use
/// pairing codes, revoke) for individually authenticated Admins, and a clean
/// read-only Stations list for Managers.
class StationProvisioningView extends StatefulWidget {
  const StationProvisioningView({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    this.readOnly = false,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;
  final bool readOnly;

  @override
  State<StationProvisioningView> createState() =>
      _StationProvisioningViewState();
}

class _StationProvisioningViewState extends State<StationProvisioningView> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _idleTimeoutController = TextEditingController(
    text: '$defaultStationIdleTimeoutSeconds',
  );

  StationDefaultView _selectedView = StationDefaultView.kitchen;
  List<StationSummary> _stations = const <StationSummary>[];
  final Map<String, StationPairingCode> _pairingCodesByStationId =
      <String, StationPairingCode>{};
  bool _loading = true;
  bool _creating = false;
  String? _busyStationId;
  String? _errorMessage;

  bool get _isReadOnly =>
      widget.readOnly || !widget.staffMember.hasRole(StaffRole.admin);

  @override
  void initState() {
    super.initState();
    _loadStations();
  }

  @override
  void didUpdateWidget(covariant StationProvisioningView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      _loadStations();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idleTimeoutController.dispose();
    super.dispose();
  }

  Future<void> _loadStations() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final stations = await widget.transport.listStations(
        accessToken: widget.accessToken,
      );
      if (!mounted) return;
      final activeCodeStationIds = stations
          .where((station) => station.pairingCodeExpiresAtUtc != null)
          .map((station) => station.id)
          .toSet();
      setState(() {
        _stations = stations;
        _pairingCodesByStationId.removeWhere(
          (stationId, _) => !activeCodeStationIds.contains(stationId),
        );
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = 'Unable to load Stations right now.';
      });
    }
  }

  Future<void> _createStation() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter a Station name.';
      });
      return;
    }

    final parsedTimeout = int.tryParse(_idleTimeoutController.text.trim());
    if (parsedTimeout == null ||
        parsedTimeout < minStationIdleTimeoutSeconds ||
        parsedTimeout > maxStationIdleTimeoutSeconds) {
      setState(() {
        _errorMessage =
            'Idle timeout must be between $minStationIdleTimeoutSeconds and '
            '$maxStationIdleTimeoutSeconds seconds.';
      });
      return;
    }

    setState(() {
      _creating = true;
      _errorMessage = null;
    });

    try {
      final created = await widget.transport.createStation(
        accessToken: widget.accessToken,
        request: CreateStationRequest(
          name: name,
          defaultView: _selectedView,
          idleTimeoutSeconds: parsedTimeout,
        ),
      );
      if (!mounted) return;
      _nameController.clear();
      _idleTimeoutController.text = '$defaultStationIdleTimeoutSeconds';
      setState(() {
        _creating = false;
        _selectedView = StationDefaultView.kitchen;
        _stations = <StationSummary>[..._stations, created];
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _errorMessage = 'Unable to create Station right now.';
      });
    }
  }

  Future<void> _editStation(StationSummary station) async {
    final updated = await showDialog<StationSummary>(
      context: context,
      builder: (_) => _EditStationDialog(
        station: station,
        onSubmit: (request) => widget.transport.updateStation(
          accessToken: widget.accessToken,
          stationId: station.id,
          request: request,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    setState(() {
      _errorMessage = null;
      _stations = _stations
          .map((item) => item.id == updated.id ? updated : item)
          .toList(growable: false);
    });
  }

  Future<void> _generatePairingCode(StationSummary station) async {
    setState(() {
      _busyStationId = station.id;
      _errorMessage = null;
    });

    try {
      final code = await widget.transport.generateStationPairingCode(
        accessToken: widget.accessToken,
        stationId: station.id,
      );
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _pairingCodesByStationId[station.id] = code;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _errorMessage = 'Unable to generate pairing code right now.';
      });
    }
  }

  Future<void> _revokeStation(StationSummary station) async {
    setState(() {
      _busyStationId = station.id;
      _errorMessage = null;
    });

    try {
      final updated = await widget.transport.revokeStation(
        accessToken: widget.accessToken,
        stationId: station.id,
      );
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _pairingCodesByStationId.remove(station.id);
        _stations = _stations
            .map((item) => item.id == updated.id ? updated : item)
            .toList(growable: false);
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyStationId = null;
        _errorMessage = 'Unable to revoke Station device right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isReadOnly = _isReadOnly;

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              isReadOnly ? 'Stations' : 'Station Provisioning',
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          if (isReadOnly)
                            const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Chip(
                                label: Text('Read-only'),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          IconButton(
                            key: const Key('refresh_stations_button'),
                            tooltip: 'Refresh Stations',
                            onPressed: _loading ? null : _loadStations,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isReadOnly
                            ? 'View provisioned counter Stations and pairing '
                                'status. Only Admins can create, pair, or '
                                'revoke Stations.'
                            : 'Create shared counter Stations, generate '
                                'short-lived single-use pairing codes, and '
                                'revoke lost or replaced tablets.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (!isReadOnly) ...<Widget>[
                        const SizedBox(height: 16),
                        TextField(
                          key: const Key('station_name_field'),
                          controller: _nameController,
                          enabled: !_creating,
                          decoration: const InputDecoration(
                            labelText: 'Station Name',
                            hintText: 'e.g. Main Kitchen or Packaging Station',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            ChoiceChip(
                              key: const Key('station_view_kitchen_option'),
                              label: const Text('Kitchen View'),
                              selected:
                                  _selectedView == StationDefaultView.kitchen,
                              onSelected: _creating
                                  ? null
                                  : (_) => setState(() {
                                        _selectedView =
                                            StationDefaultView.kitchen;
                                      }),
                            ),
                            ChoiceChip(
                              key: const Key('station_view_packaging_option'),
                              label: const Text('Packaging View'),
                              selected:
                                  _selectedView == StationDefaultView.packaging,
                              onSelected: _creating
                                  ? null
                                  : (_) => setState(() {
                                        _selectedView =
                                            StationDefaultView.packaging;
                                      }),
                            ),
                            SizedBox(
                              width: 190,
                              child: TextField(
                                key: const Key('station_idle_timeout_field'),
                                controller: _idleTimeoutController,
                                enabled: !_creating,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Idle Auto-Clear (sec)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (_errorMessage != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          key: const Key('station_provisioning_error'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      if (!isReadOnly) ...<Widget>[
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            key: const Key('create_station_button'),
                            onPressed: _creating ? null : _createStation,
                            icon: const Icon(Icons.add_to_queue),
                            label: Text(
                              _creating ? 'Creating...' : 'Create Station',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_stations.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      isReadOnly
                          ? 'No Stations provisioned yet.'
                          : 'No Stations provisioned yet. Create a Station '
                              'above to pair a shared tablet.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                ..._stations.map(
                  (station) => _StationCard(
                    station: station,
                    pairingCode: _pairingCodesByStationId[station.id],
                    busy: _busyStationId == station.id,
                    readOnly: isReadOnly,
                    onEdit: () => _editStation(station),
                    onGeneratePairingCode: () => _generatePairingCode(station),
                    onRevoke: () => _revokeStation(station),
                  ),
                ),
              if (!isReadOnly) ...<Widget>[
                const SizedBox(height: 16),
                MediaUploadPreviewCard(
                  transport: widget.transport,
                  authToken: widget.accessToken,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _StationCard extends StatelessWidget {
  const _StationCard({
    required this.station,
    required this.pairingCode,
    required this.busy,
    required this.readOnly,
    required this.onEdit,
    required this.onGeneratePairingCode,
    required this.onRevoke,
  });

  final StationSummary station;
  final StationPairingCode? pairingCode;
  final bool busy;
  final bool readOnly;
  final VoidCallback onEdit;
  final VoidCallback onGeneratePairingCode;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final viewLabel = '${station.defaultView.displayName} View';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      station.name,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Chip(
                    label: Text(station.status.displayName),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Default: $viewLabel • Idle auto-clear: '
                '${station.idleTimeoutSeconds}s',
                style: theme.textTheme.bodyMedium,
              ),
              if (!readOnly && pairingCode != null) ...<Widget>[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Single-Use Pairing Code (expires '
                        '${pairingCode!.expiresAtUtc.toUtc().toIso8601String()}'
                        '):',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        pairingCode!.pairingCode,
                        key: Key('pairing_code_value_${station.id}'),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (!readOnly) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: Key('edit_station_${station.id}'),
                      onPressed: busy ? null : onEdit,
                      icon: const Icon(Icons.edit),
                      label: const Text('Edit'),
                    ),
                    FilledButton.tonalIcon(
                      key: Key('generate_pairing_code_${station.id}'),
                      onPressed: busy ? null : onGeneratePairingCode,
                      icon: const Icon(Icons.qr_code_2),
                      label: Text(
                        station.status == StationStatus.revoked
                            ? 'Re-pair Station'
                            : 'Generate Pairing Code',
                      ),
                    ),
                    if (station.status == StationStatus.active)
                      OutlinedButton.icon(
                        key: Key('revoke_station_${station.id}'),
                        onPressed: busy ? null : onRevoke,
                        icon: const Icon(Icons.block),
                        label: const Text('Revoke Device'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EditStationDialog extends StatefulWidget {
  const _EditStationDialog({
    required this.station,
    required this.onSubmit,
  });

  final StationSummary station;
  final Future<StationSummary> Function(UpdateStationRequest request) onSubmit;

  @override
  State<_EditStationDialog> createState() => _EditStationDialogState();
}

class _EditStationDialogState extends State<_EditStationDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _idleTimeoutController;
  late StationDefaultView _selectedView;
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.station.name);
    _idleTimeoutController = TextEditingController(
      text: '${widget.station.idleTimeoutSeconds}',
    );
    _selectedView = widget.station.defaultView;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idleTimeoutController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _errorMessage = 'Please enter a Station name.');
      return;
    }

    final parsedTimeout = int.tryParse(_idleTimeoutController.text.trim());
    if (parsedTimeout == null ||
        parsedTimeout < minStationIdleTimeoutSeconds ||
        parsedTimeout > maxStationIdleTimeoutSeconds) {
      setState(
        () => _errorMessage =
            'Idle timeout must be between $minStationIdleTimeoutSeconds and '
                '$maxStationIdleTimeoutSeconds seconds.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final updated = await widget.onSubmit(
        UpdateStationRequest(
          name: name,
          defaultView: _selectedView,
          idleTimeoutSeconds: parsedTimeout,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = 'Unable to update Station right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Edit Station'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const Key('edit_station_name_field'),
                controller: _nameController,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Station Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: <Widget>[
                  ChoiceChip(
                    key: const Key('edit_station_view_kitchen_option'),
                    label: const Text('Kitchen View'),
                    selected: _selectedView == StationDefaultView.kitchen,
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() {
                              _selectedView = StationDefaultView.kitchen;
                            }),
                  ),
                  ChoiceChip(
                    key: const Key('edit_station_view_packaging_option'),
                    label: const Text('Packaging View'),
                    selected: _selectedView == StationDefaultView.packaging,
                    onSelected: _submitting
                        ? null
                        : (_) => setState(() {
                              _selectedView = StationDefaultView.packaging;
                            }),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('edit_station_idle_timeout_field'),
                controller: _idleTimeoutController,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Idle Auto-Clear (sec)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  key: const Key('edit_station_dialog_error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('edit_station_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}
