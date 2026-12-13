import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Isolated **Staff** tab inside the `Manager/Admin` workspace.
///
/// Renders full Staff Member CRUD (create PIN-only or email+password accounts,
/// edit display name/email/Roles, directly set/reset 4-digit PINs and
/// passwords, deactivate/reactivate) for individually authenticated Admins,
/// and a clean read-only Staff Member list for Managers.
class StaffAdminTab extends StatefulWidget {
  const StaffAdminTab({
    required this.transport,
    required this.accessToken,
    required this.staffMember,
    super.key,
  });

  final KitchenHeroTransport transport;
  final String accessToken;
  final StaffMemberProfile staffMember;

  @override
  State<StaffAdminTab> createState() => _StaffAdminTabState();
}

class _StaffAdminTabState extends State<StaffAdminTab> {
  List<StaffMemberSummary> _staffMembers = const <StaffMemberSummary>[];
  bool _loading = true;
  String? _busyStaffId;
  String? _errorMessage;

  bool get _isAdmin => widget.staffMember.hasRole(StaffRole.admin);

  @override
  void initState() {
    super.initState();
    _loadStaffMembers();
  }

  @override
  void didUpdateWidget(covariant StaffAdminTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) {
      _loadStaffMembers();
    }
  }

  Future<void> _loadStaffMembers() async {
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final staffMembers = await widget.transport.listStaffMembers(
        accessToken: widget.accessToken,
      );
      if (!mounted) return;
      setState(() {
        _staffMembers = staffMembers;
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
        _errorMessage = 'Unable to load Staff Members right now.';
      });
    }
  }

  Future<void> _openCreateDialog() async {
    final created = await showDialog<StaffMemberSummary>(
      context: context,
      builder: (_) => _CreateStaffMemberDialog(
        onSubmit: (request) => widget.transport.createStaffMember(
          accessToken: widget.accessToken,
          request: request,
        ),
      ),
    );
    if (!mounted || created == null) return;
    await _loadStaffMembers();
  }

  Future<void> _openEditDialog(StaffMemberSummary member) async {
    final updated = await showDialog<StaffMemberSummary>(
      context: context,
      builder: (_) => _EditStaffMemberDialog(
        member: member,
        onSubmit: (request) => widget.transport.updateStaffMember(
          accessToken: widget.accessToken,
          staffMemberId: member.id,
          request: request,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    _replaceMember(updated);
  }

  Future<void> _openResetPinDialog(StaffMemberSummary member) async {
    final updated = await showDialog<StaffMemberSummary>(
      context: context,
      builder: (_) => _ResetPinDialog(
        member: member,
        onSubmit: (pin) => widget.transport.resetStaffPin(
          accessToken: widget.accessToken,
          staffMemberId: member.id,
          request: ResetStaffPinRequest(pin: pin),
        ),
      ),
    );
    if (!mounted || updated == null) return;
    _replaceMember(updated);
  }

  Future<void> _openResetPasswordDialog(StaffMemberSummary member) async {
    final updated = await showDialog<StaffMemberSummary>(
      context: context,
      builder: (_) => _ResetPasswordDialog(
        member: member,
        onSubmit: (password) => widget.transport.resetStaffPassword(
          accessToken: widget.accessToken,
          staffMemberId: member.id,
          request: ResetStaffPasswordRequest(password: password),
        ),
      ),
    );
    if (!mounted || updated == null) return;
    _replaceMember(updated);
  }

  Future<void> _deactivateMember(StaffMemberSummary member) async {
    setState(() {
      _busyStaffId = member.id;
      _errorMessage = null;
    });

    try {
      final updated = await widget.transport.deactivateStaffMember(
        accessToken: widget.accessToken,
        staffMemberId: member.id,
      );
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
      });
      _replaceMember(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
        _errorMessage = 'Unable to deactivate Staff Member right now.';
      });
    }
  }

  Future<void> _reactivateMember(StaffMemberSummary member) async {
    setState(() {
      _busyStaffId = member.id;
      _errorMessage = null;
    });

    try {
      final updated = await widget.transport.reactivateStaffMember(
        accessToken: widget.accessToken,
        staffMemberId: member.id,
      );
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
      });
      _replaceMember(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
        _errorMessage = error.error.message;
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _busyStaffId = null;
        _errorMessage = 'Unable to reactivate Staff Member right now.';
      });
    }
  }

  void _replaceMember(StaffMemberSummary updated) {
    final next = _staffMembers
        .map((item) => item.id == updated.id ? updated : item)
        .toList()
      ..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        final nameCmp =
            a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
        return nameCmp != 0 ? nameCmp : a.id.compareTo(b.id);
      });
    setState(() {
      _staffMembers = next;
      _errorMessage = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isAdmin = _isAdmin;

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
                              'Staff Members',
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                          if (!isAdmin)
                            const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Chip(
                                label: Text('Read-only'),
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          IconButton(
                            key: const Key('refresh_staff_button'),
                            tooltip: 'Refresh Staff Members',
                            onPressed: _loading ? null : _loadStaffMembers,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isAdmin
                            ? 'Manage bistro Staff Members, assigned Roles, '
                                '4-digit Station PINs, passwords, and active '
                                'status.'
                            : 'View bistro Staff Members, assigned Roles, '
                                'login methods, and active status. Only Admins '
                                'can create or edit Staff Members.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (_errorMessage != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage!,
                          key: const Key('staff_admin_error'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      if (isAdmin) ...<Widget>[
                        const SizedBox(height: 16),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FilledButton.icon(
                            key: const Key('open_create_staff_button'),
                            onPressed: _openCreateDialog,
                            icon: const Icon(Icons.person_add),
                            label: const Text('Add Staff Member'),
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
              else if (_staffMembers.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No Staff Members found.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                )
              else
                ..._staffMembers.map(
                  (member) => _StaffMemberCard(
                    member: member,
                    isAdmin: isAdmin,
                    busy: _busyStaffId == member.id,
                    onEdit: () => _openEditDialog(member),
                    onResetPin: () => _openResetPinDialog(member),
                    onResetPassword: () => _openResetPasswordDialog(member),
                    onDeactivate: () => _deactivateMember(member),
                    onReactivate: () => _reactivateMember(member),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffMemberCard extends StatelessWidget {
  const _StaffMemberCard({
    required this.member,
    required this.isAdmin,
    required this.busy,
    required this.onEdit,
    required this.onResetPin,
    required this.onResetPassword,
    required this.onDeactivate,
    required this.onReactivate,
  });

  final StaffMemberSummary member;
  final bool isAdmin;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onResetPin;
  final VoidCallback onResetPassword;
  final VoidCallback onDeactivate;
  final VoidCallback onReactivate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleSummary = member.roles.map((r) => r.displayName).join(' • ');
    final credentialBadges = <String>[
      if (member.email != null && member.hasPassword) 'Email Login',
      if (member.hasPin) 'PIN Set',
    ];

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
                      member.displayName,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Chip(
                    label: Text(member.isActive ? 'Active' : 'Deactivated'),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                member.email ?? 'Station PIN-only',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Roles: $roleSummary',
                style: theme.textTheme.bodyMedium,
              ),
              if (credentialBadges.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: credentialBadges
                      .map(
                        (badge) => Chip(
                          label: Text(badge),
                          visualDensity: VisualDensity.compact,
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
              if (isAdmin) ...<Widget>[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton.tonalIcon(
                      key: Key('edit_staff_${member.id}'),
                      onPressed: busy ? null : onEdit,
                      icon: const Icon(Icons.edit),
                      label: const Text('Edit'),
                    ),
                    OutlinedButton.icon(
                      key: Key('reset_pin_staff_${member.id}'),
                      onPressed: busy ? null : onResetPin,
                      icon: const Icon(Icons.dialpad),
                      label: Text(member.hasPin ? 'Reset PIN' : 'Set PIN'),
                    ),
                    OutlinedButton.icon(
                      key: Key('reset_password_staff_${member.id}'),
                      onPressed: busy ? null : onResetPassword,
                      icon: const Icon(Icons.password),
                      label: Text(
                        member.hasPassword ? 'Reset Password' : 'Set Password',
                      ),
                    ),
                    if (member.isActive)
                      OutlinedButton.icon(
                        key: Key('deactivate_staff_${member.id}'),
                        onPressed: busy ? null : onDeactivate,
                        icon: const Icon(Icons.person_off),
                        label: const Text('Deactivate'),
                      )
                    else
                      FilledButton.icon(
                        key: Key('reactivate_staff_${member.id}'),
                        onPressed: busy ? null : onReactivate,
                        icon: const Icon(Icons.person),
                        label: const Text('Reactivate'),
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

class _CreateStaffMemberDialog extends StatefulWidget {
  const _CreateStaffMemberDialog({required this.onSubmit});

  final Future<StaffMemberSummary> Function(CreateStaffMemberRequest request)
      onSubmit;

  @override
  State<_CreateStaffMemberDialog> createState() =>
      _CreateStaffMemberDialogState();
}

class _CreateStaffMemberDialogState extends State<_CreateStaffMemberDialog> {
  final TextEditingController _displayNameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();
  final Set<StaffRole> _selectedRoles = <StaffRole>{};
  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _displayNameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final displayName = _displayNameController.text.trim();
    if (displayName.isEmpty) {
      setState(() => _errorMessage = 'Display name is required.');
      return;
    }
    if (_selectedRoles.isEmpty) {
      setState(() => _errorMessage = 'Select at least one Role.');
      return;
    }
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final pin = _pinController.text.trim();

    if (rolesRequireEmailPassword(_selectedRoles) &&
        (email.isEmpty || password.isEmpty)) {
      setState(
        () => _errorMessage =
            'Admin, Manager, and Driver Staff Members require an email and '
                'password.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final created = await widget.onSubmit(
        CreateStaffMemberRequest(
          displayName: displayName,
          email: email.isEmpty ? null : email,
          password: password.isEmpty ? null : password,
          pin: pin.isEmpty ? null : pin,
          roles: StaffRole.values
              .where(_selectedRoles.contains)
              .toList(growable: false),
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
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
        _errorMessage = 'Unable to create Staff Member right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final requiresEmailPassword = rolesRequireEmailPassword(_selectedRoles);

    return AlertDialog(
      title: const Text('Add Staff Member'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const Key('create_staff_display_name_field'),
                controller: _displayNameController,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Display Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Text('Assigned Roles', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: StaffRole.values
                    .map(
                      (role) => FilterChip(
                        key: Key('create_staff_role_${role.wireValue}'),
                        label: Text(role.displayName),
                        selected: _selectedRoles.contains(role),
                        onSelected: _submitting
                            ? null
                            : (selected) => setState(() {
                                  if (selected) {
                                    _selectedRoles.add(role);
                                  } else {
                                    _selectedRoles.remove(role);
                                  }
                                }),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('create_staff_email_field'),
                controller: _emailController,
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: requiresEmailPassword
                      ? 'Email Address (Required)'
                      : 'Email Address (Optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('create_staff_password_field'),
                controller: _passwordController,
                enabled: !_submitting,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: requiresEmailPassword
                      ? 'Password (Required, min $minStaffPasswordLength chars)'
                      : 'Password (Optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('create_staff_pin_field'),
                controller: _pinController,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                maxLength: staffPinLength,
                decoration: const InputDecoration(
                  labelText: '4-Digit Station PIN',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  key: const Key('create_staff_dialog_error'),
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
          key: const Key('create_staff_cancel_button'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('create_staff_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Creating...' : 'Create'),
        ),
      ],
    );
  }
}

class _EditStaffMemberDialog extends StatefulWidget {
  const _EditStaffMemberDialog({
    required this.member,
    required this.onSubmit,
  });

  final StaffMemberSummary member;
  final Future<StaffMemberSummary> Function(UpdateStaffMemberRequest request)
      onSubmit;

  @override
  State<_EditStaffMemberDialog> createState() => _EditStaffMemberDialogState();
}

class _EditStaffMemberDialogState extends State<_EditStaffMemberDialog> {
  late final TextEditingController _displayNameController;
  late final TextEditingController _emailController;
  late final Set<StaffRole> _selectedRoles;
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController(
      text: widget.member.displayName,
    );
    _emailController = TextEditingController(text: widget.member.email ?? '');
    _selectedRoles = widget.member.roles.toSet();
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final displayName = _displayNameController.text.trim();
    if (displayName.isEmpty) {
      setState(() => _errorMessage = 'Display name is required.');
      return;
    }
    if (_selectedRoles.isEmpty) {
      setState(() => _errorMessage = 'Select at least one Role.');
      return;
    }
    final email = _emailController.text.trim();

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final updated = await widget.onSubmit(
        UpdateStaffMemberRequest(
          displayName: displayName,
          email: email.isEmpty ? null : email,
          roles: StaffRole.values
              .where(_selectedRoles.contains)
              .toList(growable: false),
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
        _errorMessage = 'Unable to update Staff Member right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Edit Staff Member'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const Key('edit_staff_display_name_field'),
                controller: _displayNameController,
                enabled: !_submitting,
                decoration: const InputDecoration(
                  labelText: 'Display Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('edit_staff_email_field'),
                controller: _emailController,
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Email Address (Optional for Cook/Packager)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Text('Assigned Roles', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: StaffRole.values
                    .map(
                      (role) => FilterChip(
                        key: Key('edit_staff_role_${role.wireValue}'),
                        label: Text(role.displayName),
                        selected: _selectedRoles.contains(role),
                        onSelected: _submitting
                            ? null
                            : (selected) => setState(() {
                                  if (selected) {
                                    _selectedRoles.add(role);
                                  } else {
                                    _selectedRoles.remove(role);
                                  }
                                }),
                      ),
                    )
                    .toList(growable: false),
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  key: const Key('edit_staff_dialog_error'),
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
          key: const Key('edit_staff_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}

class _ResetPinDialog extends StatefulWidget {
  const _ResetPinDialog({
    required this.member,
    required this.onSubmit,
  });

  final StaffMemberSummary member;
  final Future<StaffMemberSummary> Function(String pin) onSubmit;

  @override
  State<_ResetPinDialog> createState() => _ResetPinDialogState();
}

class _ResetPinDialogState extends State<_ResetPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _pinController.text.trim();
    if (!isValidStaffPin(pin)) {
      setState(() => _errorMessage = 'PIN must be exactly 4 digits.');
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final updated = await widget.onSubmit(pin);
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
        _errorMessage = 'Unable to update PIN right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        '${widget.member.hasPin ? 'Reset' : 'Set'} PIN — '
        '${widget.member.displayName}',
      ),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const Key('reset_pin_field'),
                controller: _pinController,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                maxLength: staffPinLength,
                decoration: const InputDecoration(
                  labelText: 'New 4-Digit PIN',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  key: const Key('reset_pin_dialog_error'),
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
          key: const Key('reset_pin_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Saving...' : 'Save PIN'),
        ),
      ],
    );
  }
}

class _ResetPasswordDialog extends StatefulWidget {
  const _ResetPasswordDialog({
    required this.member,
    required this.onSubmit,
  });

  final StaffMemberSummary member;
  final Future<StaffMemberSummary> Function(String password) onSubmit;

  @override
  State<_ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<_ResetPasswordDialog> {
  final TextEditingController _passwordController = TextEditingController();
  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _passwordController.text;
    if (password.length < minStaffPasswordLength) {
      setState(
        () => _errorMessage =
            'Password must be at least $minStaffPasswordLength characters.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final updated = await widget.onSubmit(password);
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
        _errorMessage = 'Unable to update password right now.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        '${widget.member.hasPassword ? 'Reset' : 'Set'} Password — '
        '${widget.member.displayName}',
      ),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                key: const Key('reset_password_field'),
                controller: _passwordController,
                enabled: !_submitting,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText:
                      'New Password (min $minStaffPasswordLength characters)',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  key: const Key('reset_password_dialog_error'),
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
          key: const Key('reset_password_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? 'Saving...' : 'Save Password'),
        ),
      ],
    );
  }
}
