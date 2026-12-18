import 'package:kitchen_hero_app/src/widgets/tablet_controls.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared dialog for adding an ad-hoc **Pack Item** to an active **Catering
/// Order**, used by both Manager Order Detail and the Packaging Board.
class AddAdHocPackItemDialog extends StatefulWidget {
  const AddAdHocPackItemDialog({super.key});

  @override
  State<AddAdHocPackItemDialog> createState() => _AddAdHocPackItemDialogState();
}

class _AddAdHocPackItemDialogState extends State<AddAdHocPackItemDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _quantityController =
      TextEditingController(text: '1');
  final TextEditingController _unitController =
      TextEditingController(text: 'pack');
  final TextEditingController _dietaryController = TextEditingController();
  final TextEditingController _labelTemplateController =
      TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  PackZone _zone = PackZone.dry;
  PackPrepHorizon _prepHorizon = PackPrepHorizon.advance;
  String? _errorText;

  @override
  void dispose() {
    _nameController.dispose();
    _quantityController.dispose();
    _unitController.dispose();
    _dietaryController.dispose();
    _labelTemplateController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _submit() {
    final qty = double.tryParse(_quantityController.text.trim());
    if (qty == null || qty <= 0) {
      setState(() => _errorText = 'Quantity must be greater than zero.');
      return;
    }
    final tags = _dietaryController.text
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    final labelTemplate = _labelTemplateController.text.trim();
    final notes = _notesController.text.trim();
    final request = CreateAdHocPackItemRequest(
      componentName: _nameController.text.trim(),
      quantity: qty,
      unitLabel: _unitController.text.trim(),
      zone: _zone,
      prepHorizon: _prepHorizon,
      dietaryTags: tags,
      labelTemplate: labelTemplate.isEmpty ? null : labelTemplate,
      packNotes: notes.isEmpty ? null : notes,
    );
    final error = validateCreateAdHocPackItemRequest(request);
    if (error != null) {
      setState(() => _errorText = error.message);
      return;
    }
    Navigator.of(context).pop(request);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('add_adhoc_pack_item_dialog'),
      title: const Text('Add Ad-Hoc Pack Item'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_errorText != null) ...<Widget>[
                Text(
                  _errorText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                key: const Key('adhoc_component_name_field'),
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Component Name *',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('adhoc_quantity_field'),
                      controller: _quantityController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Quantity *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('adhoc_unit_label_field'),
                      controller: _unitController,
                      decoration: const InputDecoration(
                        labelText: 'Unit Label *',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<PackZone>(
                      key: const Key('adhoc_zone_dropdown'),
                      initialValue: _zone,
                      decoration: const InputDecoration(
                        labelText: 'Zone',
                        border: OutlineInputBorder(),
                      ),
                      items: PackZone.values
                          .map(
                            (z) => DropdownMenuItem<PackZone>(
                              value: z,
                              child: Text(z.displayName),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (value) {
                        if (value != null) setState(() => _zone = value);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<PackPrepHorizon>(
                      key: const Key('adhoc_horizon_dropdown'),
                      initialValue: _prepHorizon,
                      decoration: const InputDecoration(
                        labelText: 'Prep Horizon',
                        border: OutlineInputBorder(),
                      ),
                      items: PackPrepHorizon.values
                          .map(
                            (h) => DropdownMenuItem<PackPrepHorizon>(
                              value: h,
                              child: Text(h.displayName),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (value) {
                        if (value != null) setState(() => _prepHorizon = value);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('adhoc_dietary_tags_field'),
                controller: _dietaryController,
                decoration: const InputDecoration(
                  labelText: 'Dietary Tags (comma-separated)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('adhoc_label_template_field'),
                controller: _labelTemplateController,
                decoration: const InputDecoration(
                  labelText: 'Label Instructions / Template',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('adhoc_pack_notes_field'),
                controller: _notesController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Pack Notes',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        const TabletDialogCancelButton(),
        FilledButton(
          key: const Key('confirm_add_adhoc_button'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(140, kMinTabletTouchTargetHeight),
          ),
          onPressed: _submit,
          child: const Text('Add Item'),
        ),
      ],
    );
  }
}
