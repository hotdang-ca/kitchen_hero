import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

/// Shared dialog for confirming a client **Picked Up** **Handoff** on a
/// `packed` pick-up **Catering Order** from either the Packaging Board or the
/// Manager Orders detail view.
class ClientPickupDialog extends StatefulWidget {
  const ClientPickupDialog({
    required this.orderNumber,
    required this.clientName,
    this.containerCount,
    super.key,
  });

  final String orderNumber;
  final String clientName;
  final int? containerCount;

  @override
  State<ClientPickupDialog> createState() => _ClientPickupDialogState();
}

class _ClientPickupDialogState extends State<ClientPickupDialog> {
  final TextEditingController _recipientController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  @override
  void dispose() {
    _recipientController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final containerSummary = widget.containerCount == null
        ? ''
        : ' (${widget.containerCount} container(s))';
    return AlertDialog(
      key: const Key('client_pickup_dialog'),
      title: Text('Mark ${widget.orderNumber} Picked Up'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              'Confirm client pickup handoff for ${widget.clientName}'
              '$containerSummary.',
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('client_pickup_recipient_field'),
              controller: _recipientController,
              decoration: const InputDecoration(
                labelText: 'Recipient Name (Optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('client_pickup_note_field'),
              controller: _noteController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Handoff Note (Optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(96, 56),
          ),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('client_pickup_confirm_button'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(168, 56),
          ),
          onPressed: () {
            final recipient = _recipientController.text.trim();
            final note = _noteController.text.trim();
            Navigator.of(context).pop(
              RecordClientPickupRequest(
                recipientName: recipient.isEmpty ? null : recipient,
                note: note.isEmpty ? null : note,
              ),
            );
          },
          child: const Text('Confirm Picked Up'),
        ),
      ],
    );
  }
}
