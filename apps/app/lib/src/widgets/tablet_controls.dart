import 'package:material_ui/material_ui.dart';

/// Minimum touch target height (in logical pixels) for interactive controls
/// on shared counter tablets, sized for wet or gloved hands.
const double kMinTabletTouchTargetHeight = 56;

/// Glove-friendly [ChoiceChip] enforcing [kMinTabletTouchTargetHeight].
class TabletChoiceChip extends StatelessWidget {
  const TabletChoiceChip({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.chipKey,
    super.key,
  });

  final Key? chipKey;
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kMinTabletTouchTargetHeight,
      child: ChoiceChip(
        key: chipKey,
        label: Text(label),
        selected: selected,
        onSelected: (_) => onSelected(),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }
}

/// Glove-friendly dialog Cancel [TextButton] enforcing
/// [kMinTabletTouchTargetHeight].
class TabletDialogCancelButton extends StatelessWidget {
  const TabletDialogCancelButton({
    this.label = 'Cancel',
    this.onPressed,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(100, kMinTabletTouchTargetHeight),
      ),
      onPressed: onPressed ?? () => Navigator.of(context).pop(),
      child: Text(label),
    );
  }
}
