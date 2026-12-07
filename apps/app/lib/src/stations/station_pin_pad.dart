import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Large glove-friendly 4-digit PIN entry pad for shared Station tablets.
class StationPinPad extends StatelessWidget {
  const StationPinPad({
    required this.staffMember,
    required this.enteredLength,
    required this.isSubmitting,
    required this.onDigitPressed,
    required this.onBackspacePressed,
    required this.onClearPressed,
    required this.onBackPressed,
    this.errorMessage,
    super.key,
  });

  final StationStaffMember staffMember;
  final int enteredLength;
  final bool isSubmitting;
  final ValueChanged<String> onDigitPressed;
  final VoidCallback onBackspacePressed;
  final VoidCallback onClearPressed;
  final VoidCallback onBackPressed;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roleSummary = staffMember.roleSummary;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: const Key('pin_back_button'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(56, 56),
                        ),
                        onPressed: isSubmitting ? null : onBackPressed,
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Back'),
                      ),
                      const Spacer(),
                      if (isSubmitting)
                        const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: <Widget>[
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: theme.colorScheme.primaryContainer,
                        foregroundColor: theme.colorScheme.onPrimaryContainer,
                        child: Text(
                          staffMember.initials,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              staffMember.displayName,
                              style: theme.textTheme.headlineSmall,
                            ),
                            if (roleSummary.isNotEmpty)
                              Text(
                                roleSummary,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Enter your 4-digit PIN',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    key: const Key('pin_dots_indicator'),
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List<Widget>.generate(staffPinLength, (index) {
                      final filled = index < enteredLength;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: filled
                                ? theme.colorScheme.primary
                                : Colors.transparent,
                            border: Border.all(
                              color: filled
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.outline,
                              width: 2,
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  if (errorMessage != null) ...<Widget>[
                    const SizedBox(height: 16),
                    Container(
                      key: const Key('pin_error_banner'),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.error_outline,
                            color: theme.colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              errorMessage!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  _KeypadRow(
                    children: <Widget>[
                      _DigitButton(
                        digit: '1',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '2',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '3',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _KeypadRow(
                    children: <Widget>[
                      _DigitButton(
                        digit: '4',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '5',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '6',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _KeypadRow(
                    children: <Widget>[
                      _DigitButton(
                        digit: '7',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '8',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _DigitButton(
                        digit: '9',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _KeypadRow(
                    children: <Widget>[
                      _ActionKeyButton(
                        key: const Key('pin_key_clear'),
                        label: 'Clear',
                        enabled: !isSubmitting && enteredLength > 0,
                        onPressed: onClearPressed,
                      ),
                      _DigitButton(
                        digit: '0',
                        enabled: !isSubmitting,
                        onPressed: onDigitPressed,
                      ),
                      _ActionKeyButton(
                        key: const Key('pin_key_backspace'),
                        icon: Icons.backspace_outlined,
                        tooltip: 'Delete digit',
                        enabled: !isSubmitting && enteredLength > 0,
                        onPressed: onBackspacePressed,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeypadRow extends StatelessWidget {
  const _KeypadRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        for (var i = 0; i < children.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 12),
          Expanded(child: children[i]),
        ],
      ],
    );
  }
}

class _DigitButton extends StatelessWidget {
  const _DigitButton({
    required this.digit,
    required this.enabled,
    required this.onPressed,
  });

  final String digit;
  final bool enabled;
  final ValueChanged<String> onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FilledButton.tonal(
      key: Key('pin_key_$digit'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 68),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      onPressed: enabled ? () => onPressed(digit) : null,
      child: Text(
        digit,
        style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ActionKeyButton extends StatelessWidget {
  const _ActionKeyButton({
    required this.enabled,
    required this.onPressed,
    this.label,
    this.icon,
    this.tooltip,
    super.key,
  });

  final bool enabled;
  final VoidCallback onPressed;
  final String? label;
  final IconData? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final button = OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 68),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      onPressed: enabled ? onPressed : null,
      child: icon != null
          ? Icon(icon, size: 26)
          : Text(
              label ?? '',
              style: Theme.of(context).textTheme.titleMedium,
            ),
    );
    final tooltipMessage = tooltip;
    if (tooltipMessage != null) {
      return Tooltip(message: tooltipMessage, child: button);
    }
    return button;
  }
}
