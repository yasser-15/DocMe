import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/not_available.dart';
import '../../app/photo_card.dart';
import '../../app/result_builder.dart';
import '../../app/select_chip.dart';
import '../../app/text_field.dart';
import '../../data/app_settings.dart';
import '../../data/backend.dart';
import '../../data/label.dart';
import '../../data/order_controller.dart';
import '../../data/photo_reader.dart';
import '../settings/home_address.dart';
import 'orders.dart';
import 'pharmacy_list.dart';

Future<void> orderMedicines(BuildContext context, Account account) =>
    Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => OrderPage(account: account)),
    );

/// Photograph a prescription, check what was read, pick a pharmacy, send.
class OrderPage extends StatefulWidget {
  const OrderPage({super.key, required this.account});

  final Account account;

  @override
  State<OrderPage> createState() => _OrderPageState();
}

class _OrderPageState extends State<OrderPage> {
  /// The server's limits.
  static const _maxItems = 20;
  static const _maxItemLength = 150;

  /// With a condition of 100 as well, this stays below the server's 500.
  static const _maxWords = 300;

  static const _collect = 'I collect it';
  static const _deliver = 'Delivery';

  ReadPhoto? _photo;
  List<String> _items = const [];
  Pharmacy? _pharmacy;
  bool _delivery = false;
  bool _busy = false;

  /// The same for every attempt at one order, so that a lost answer does not
  /// lead to two of them.
  String? _requestId;

  /// One of the patient's own conditions, and what they wrote.
  String? _condition;
  final _words = TextEditingController();

  String get _reason => [
    ?_condition,
    if (_words.text.trim() case final words when words.isNotEmpty) words,
  ].join('\n');

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _change(VoidCallback change) => setState(() {
    change();
    _requestId = null;
  });

  void _onPhoto(ReadPhoto photo) => _change(() {
    _photo = photo;
    _items = [
      for (final medicine in readLabel(photo.lines))
        // Without a strength it is a guess, and the pharmacy has the photo.
        if (medicine.strength.isNotEmpty) medicine.label,
    ].take(_maxItems).toList();
  });

  /// Changes the item at [index], or adds one when null.
  Future<void> _edit([int? index]) async {
    final text = await showCupertinoDialog<String>(
      context: context,
      builder: (_) => _ItemDialog(initial: index == null ? '' : _items[index]),
    );
    if (text == null || text.isEmpty || !mounted) return;
    _change(
      () => _items = [
        for (final (i, item) in _items.indexed) i == index ? text : item,
        if (index == null) text,
      ],
    );
  }

  Future<void> _send() async {
    final pharmacy = _pharmacy!;
    var address = SettingsScope.of(context).homeAddress;
    if (_delivery && address.isEmpty) {
      await editHomeAddress(context);
      if (!mounted) return;
      address = SettingsScope.of(context).homeAddress;
      if (address.isEmpty) return;
    }
    final sure = await confirm(
      context,
      title: 'Send to ${pharmacy.name}?',
      message:
          'The pharmacy gets the photo of your prescription, '
          '${_reason.isEmpty ? '' : 'what it is for, '}your name'
          '${_delivery ? ', your address' : ''} and your contact details. You '
          'pay the pharmacy, not DocMe.',
      action: 'Send order',
      isDestructive: false,
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    final result = await widget.account.orders.place(
      requestId: _requestId ??= newRequestId(),
      pharmacy: pharmacy,
      photo: _photo!.jpeg,
      items: _items,
      reason: _reason,
      address: _delivery ? address : null,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case Ok():
        await showNotAvailable(
          context,
          title: 'Order sent',
          message:
              '${pharmacy.name} still has to confirm it. You see the answer on '
              'Today. Keep the paper prescription: the pharmacy may ask for it.',
        );
        if (mounted) Navigator.of(context).pop();
      case Err(:final failure):
        await showNotAvailable(
          context,
          title: 'Not sent',
          message: failure.message,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pharmacy = _pharmacy;
    final ready = _photo != null && pharmacy != null;
    return DetailPage(
      title: 'Order medicines',
      actionBar: SizedBox(
        width: double.infinity,
        child: DocMeButton(
          label: _busy
              ? 'Sending…'
              : _photo == null
              ? 'Add the prescription first'
              : pharmacy == null
              ? 'Choose a pharmacy'
              : 'Send order',
          onTap: ready && !_busy ? _send : null,
        ),
      ),
      children: [
        PhotoCard(
          reader: widget.account.photos,
          photo: _photo,
          title: 'Photograph the prescription',
          message: 'Lay it flat, in good light, with every line in the photo.',
          onPhoto: _onPhoto,
        ),
        if (_photo != null) ..._itemList(context),
        ListenableBuilder(
          listenable: widget.account.record,
          builder: (context, _) => _reasonSection(context),
        ),
        const SectionHeader('Pharmacies'),
        ResultBuilder(
          load: widget.account.pharmacies,
          builder: (context, pharmacies) => PharmacyList(
            account: widget.account,
            pharmacies: pharmacies,
            selected: pharmacy,
            belowSelected: pharmacy != null && pharmacy.delivers
                ? _deliveryChoice(context)
                : null,
            onSelected: (chosen) => _change(() {
              _pharmacy = chosen;
              _delivery = _delivery && chosen.delivers;
            }),
          ),
        ),
        ListenableBuilder(
          listenable: widget.account.orders,
          builder: (context, _) => widget.account.orders.orders.isEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: DocMeButton.quiet(
                    context,
                    label: 'Your orders',
                    onTap: () => showOrders(context, widget.account.orders),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _reasonSection(BuildContext context) {
    final conditions = {
      for (final entry in widget.account.record.history(HistoryKind.condition))
        entry.title,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('What are they for?'),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            'Optional. The pharmacy sees only what you choose or write here, '
            'and nothing else from your medical file.',
            style: TextStyle(
              fontSize: 14,
              color: DocMeTokens.of(context).inkMuted,
            ),
          ),
        ),
        if (conditions.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final condition in conditions)
                SelectChip(
                  label: condition,
                  selected: condition == _condition,
                  onTap: () => _change(
                    () =>
                        _condition = condition == _condition ? null : condition,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        DocMeTextField(
          controller: _words,
          label: 'Such as a sore throat',
          capitalization: TextCapitalization.sentences,
          maxLength: _maxWords,
          onChanged: () => _change(() {}),
          onSubmitted: () => FocusManager.instance.primaryFocus?.unfocus(),
        ),
      ],
    );
  }

  List<Widget> _itemList(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return [
      const SectionHeader('To order'),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(
          _items.isEmpty
              ? 'The text could not be read well enough. The pharmacy reads '
                    'the photo itself, so you can send it as it is.'
              : 'Read from your photo. Correct mistakes and remove what you '
                    'don’t need. The pharmacy checks it against the photo.',
          style: TextStyle(fontSize: 14, color: tokens.inkMuted),
        ),
      ),
      if (_items.isNotEmpty) ...[
        ContentGroup(
          children: [
            for (final (i, item) in _items.indexed)
              ContentTile(
                icon: CupertinoIcons.capsule_fill,
                accent: DocMeAccent.medication,
                title: item,
                subtitle: 'Tap to change',
                onTap: () => _edit(i),
                trailing: Pressable(
                  semanticLabel: 'Remove $item',
                  onTap: () => _change(() => _items = [..._items]..removeAt(i)),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      CupertinoIcons.xmark,
                      size: 16,
                      color: tokens.inkMuted,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (_items.length < _maxItems)
        DocMeButton.quiet(
          context,
          label: 'Add a medicine',
          icon: CupertinoIcons.add,
          onTap: _edit,
        ),
    ];
  }

  Widget _deliveryChoice(BuildContext context) {
    final address = SettingsScope.of(context).homeAddress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        ChoiceChips(
          options: const [_collect, _deliver],
          selected: _delivery ? _deliver : _collect,
          onSelected: (choice) => _change(() => _delivery = choice == _deliver),
        ),
        if (_delivery)
          ContentGroup(
            children: [
              ContentTile(
                icon: CupertinoIcons.location_solid,
                accent: DocMeAccent.info,
                title: 'Your address',
                subtitle: address.isEmpty ? 'Add where to deliver' : address,
                onTap: () async {
                  await editHomeAddress(context);
                  if (mounted) _change(() {});
                },
              ),
            ],
          ),
      ],
    );
  }
}

class _ItemDialog extends StatefulWidget {
  const _ItemDialog({required this.initial});

  final String initial;

  @override
  State<_ItemDialog> createState() => _ItemDialogState();
}

class _ItemDialogState extends State<_ItemDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text.trim());

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return CupertinoAlertDialog(
      title: const Text('Medicine'),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          maxLength: _OrderPageState._maxItemLength,
          placeholder: 'Name and strength',
          textCapitalization: TextCapitalization.words,
          onSubmitted: (_) => _done(),
          style: TextStyle(fontSize: 16, color: tokens.ink),
          placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _done,
          child: const Text('Done'),
        ),
      ],
    );
  }
}
