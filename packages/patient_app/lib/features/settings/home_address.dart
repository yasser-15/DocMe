import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/app_settings.dart';

/// Asks for the address for home visits and deliveries, and saves it.
Future<void> editHomeAddress(BuildContext context) => showCupertinoDialog<void>(
  context: context,
  builder: (_) => const _HomeAddressDialog(),
);

class _HomeAddressDialog extends StatefulWidget {
  const _HomeAddressDialog();

  @override
  State<_HomeAddressDialog> createState() => _HomeAddressDialogState();
}

class _HomeAddressDialogState extends State<_HomeAddressDialog> {
  TextEditingController? _address;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _address ??= TextEditingController(
      text: SettingsScope.of(context).homeAddress,
    );
  }

  @override
  void dispose() {
    _address?.dispose();
    super.dispose();
  }

  void _save() {
    SettingsScope.of(context).homeAddress = _address!.text;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return CupertinoAlertDialog(
      title: const Text('Home address'),
      content: Column(
        spacing: 12,
        children: [
          const Text('For home visits and deliveries.'),
          CupertinoTextField(
            controller: _address,
            autofocus: true,
            minLines: 2,
            maxLines: 3,
            placeholder: 'Street, building, city',
            keyboardType: TextInputType.streetAddress,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.fullStreetAddress],
            style: TextStyle(fontSize: 16, color: tokens.ink),
            placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
