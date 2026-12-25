import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/photo_card.dart';
import '../../app/text_field.dart';
import '../../app/wheel_sheet.dart';
import '../../data/id_card.dart';
import '../../data/photo_reader.dart';
import '../../data/record_controller.dart';

/// Creates the medical file from the identity card, or corrects it.
Future<void> editIdentity(
  BuildContext context,
  RecordController record,
  PhotoReader photos,
) => Navigator.of(context).push(
  CupertinoPageRoute<void>(
    builder: (_) => IdentityPage(record: record, photos: photos),
  ),
);

/// What is on the identity card, typed in or read from photos of both sides.
/// The photos stay on this page: they are not saved or sent.
class IdentityPage extends StatefulWidget {
  const IdentityPage({super.key, required this.record, required this.photos});

  final RecordController record;
  final PhotoReader photos;

  @override
  State<IdentityPage> createState() => _IdentityPageState();
}

class _IdentityPageState extends State<IdentityPage> {
  static const _notStated = 'Not stated';

  late final _file = widget.record.file;
  // Where DocMe starts. The card says it when it is from somewhere else.
  late final _country = TextEditingController(text: _file?.country ?? 'MAR');
  late final _number = TextEditingController(text: _file?.idNumber);
  late final _surname = TextEditingController(text: _file?.surname);
  late final _givenNames = TextEditingController(text: _file?.givenNames);
  late final _birthPlace = TextEditingController(text: _file?.birthPlace);
  late final _address = TextEditingController(text: _file?.address);
  late final _father = TextEditingController(text: _file?.fatherName);
  late final _mother = TextEditingController(text: _file?.motherName);
  late DateTime? _birthDate = _file?.birthDate;
  late DateTime? _expiresOn = _file?.cardExpiresOn;
  late Sex? _sex = _file?.sex;

  ReadPhoto? _front;
  ReadPhoto? _back;
  IdCard _card = const IdCard();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final field in [
      _country,
      _number,
      _surname,
      _givenNames,
      _birthPlace,
      _address,
      _father,
      _mother,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  /// Fills in what the photos say. Reading the second side leaves alone what the
  /// user corrected after the first.
  void _read() {
    final before = _card;
    final card = readIdCard([
      ?_front?.lines,
      ?_back?.lines,
    ], now: widget.record.now);
    void fill(TextEditingController field, String Function(IdCard) value) {
      if (value(card).isNotEmpty && value(card) != value(before)) {
        field.text = value(card);
      }
    }

    setState(() {
      _card = card;
      _error = null;
      fill(_country, (c) => c.country);
      fill(_number, (c) => c.idNumber);
      fill(_surname, (c) => c.surname);
      fill(_givenNames, (c) => c.givenNames);
      fill(_birthPlace, (c) => c.birthPlace);
      fill(_address, (c) => c.address);
      fill(_father, (c) => c.fatherName);
      fill(_mother, (c) => c.motherName);
      if (card.birthDate != before.birthDate) {
        _birthDate = card.birthDate ?? _birthDate;
      }
      if (card.expiresOn != before.expiresOn) {
        _expiresOn = card.expiresOn ?? _expiresOn;
      }
      if (card.sex != before.sex) _sex = card.sex ?? _sex;
    });
  }

  Future<DateTime?> _pickDay(DateTime initial, {DateTime? last}) {
    FocusManager.instance.primaryFocus?.unfocus();
    var picked = initial;
    return showWheel(
      context,
      wheel: CupertinoDatePicker(
        mode: CupertinoDatePickerMode.date,
        initialDateTime: initial,
        minimumYear: 1900,
        maximumDate: last,
        onDateTimeChanged: (value) => picked = value,
      ),
      picked: () => picked,
    );
  }

  Future<void> _pickBirthDate() async {
    final now = widget.record.now;
    final today = DateTime(now.year, now.month, now.day);
    final start = _birthDate ?? DateTime(now.year - 30);
    final picked = await _pickDay(
      start.isAfter(today) ? today : start,
      last: today,
    );
    if (picked != null && mounted) setState(() => _birthDate = picked);
  }

  Future<void> _pickExpiry() async {
    final now = widget.record.now;
    final picked = await _pickDay(
      _expiresOn ?? DateTime(now.year, now.month, now.day),
    );
    if (picked != null && mounted) setState(() => _expiresOn = picked);
  }

  Future<void> _save() async {
    final birthDate = _birthDate;
    final missing = [
      if (_country.text.trim().isEmpty) 'the country',
      if (_number.text.trim().isEmpty) 'the identity number',
      if (_surname.text.trim().isEmpty) 'the surname',
      if (_givenNames.text.trim().isEmpty) 'the given names',
      if (birthDate == null) 'the date of birth',
    ];
    if (birthDate == null || missing.isNotEmpty) {
      setState(() => _error = 'Still missing: ${missing.join(', ')}.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await widget.record.saveFile(
      MedicalFile(
        country: _country.text.trim(),
        idNumber: _number.text.trim(),
        surname: _surname.text.trim(),
        givenNames: _givenNames.text.trim(),
        birthDate: birthDate,
        sex: _sex,
        birthPlace: _birthPlace.text.trim(),
        address: _address.text.trim(),
        fatherName: _father.text.trim(),
        motherName: _mother.text.trim(),
        cardExpiresOn: _expiresOn,
      ),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure?.message;
    });
    if (failure == null) Navigator.of(context).pop();
  }

  String get _advice {
    if (_card.isEmpty) {
      return 'Nothing could be read. Try again closer, flat and in good light, '
          'or type it in.';
    }
    return [
      'Check every field against your card before you save, above all the '
          'number: photos are not always read correctly.',
      if (_card.country != 'MAR' && _card.country.isNotEmpty)
        'If your card also has a personal number that stays the same when you '
            'renew it, use that one.',
      if (_back == null)
        'Add the back too: it has your address.'
      else if (_front == null)
        'Add the front too: it has your place of birth.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return DetailPage(
      title: 'Identity card',
      actionBar: SizedBox(
        width: double.infinity,
        child: DocMeButton(
          label: _busy
              ? 'Saving…'
              : _file == null
              ? 'Create my medical file'
              : 'Save',
          onTap: _busy ? null : _save,
        ),
      ),
      children: [
        PhotoCard(
          reader: widget.photos,
          photo: _front,
          title: 'Front of the card',
          message: 'Read on your phone. The photo is not saved or sent.',
          onPhoto: (photo) {
            _front = photo;
            _read();
          },
        ),
        const SizedBox(height: 12),
        PhotoCard(
          reader: widget.photos,
          photo: _back,
          title: 'Back of the card',
          message: 'Include the lines of code at the bottom.',
          onPhoto: (photo) {
            _back = photo;
            _read();
          },
        ),
        if (_front != null || _back != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _advice,
                style: TextStyle(fontSize: 15, height: 1.35, color: tokens.ink),
              ),
            ),
          ),
        const SectionHeader('Identity'),
        _field(
          _number,
          'Identity number',
          capitalization: TextCapitalization.characters,
        ),
        _field(
          _country,
          'Country code on the card, such as MAR',
          capitalization: TextCapitalization.characters,
        ),
        _field(_surname, 'Surname'),
        _field(_givenNames, 'Given names'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.calendar,
              accent: DocMeAccent.primary,
              title: switch (_birthDate) {
                null => 'Choose a date',
                final day => formatDate(day),
              },
              subtitle: 'Date of birth',
              onTap: _pickBirthDate,
            ),
          ],
        ),
        const SizedBox(height: 12),
        ChoiceChips(
          options: [for (final sex in Sex.values) sex.label, _notStated],
          selected: _sex?.label ?? _notStated,
          onSelected: (label) => setState(
            () => _sex = Sex.values.where((s) => s.label == label).firstOrNull,
          ),
        ),
        const SectionHeader('Optional'),
        _field(_birthPlace, 'Place of birth'),
        _field(_address, 'Address'),
        _field(_father, 'Father’s name'),
        _field(_mother, 'Mother’s name'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.creditcard,
              accent: DocMeAccent.neutral,
              title: switch (_expiresOn) {
                null => 'Choose a date',
                final day => formatDate(day),
              },
              subtitle: 'Card valid until',
              onTap: _pickExpiry,
            ),
          ],
        ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(
                  fontSize: 15,
                  color: tokens.accent(DocMeAccent.emergency),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// With the label above it, so that it is still there once filled in.
  Widget _field(
    TextEditingController controller,
    String label, {
    TextCapitalization capitalization = TextCapitalization.words,
  }) {
    final tokens = DocMeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              label,
              style: TextStyle(fontSize: 14, color: tokens.inkMuted),
            ),
          ),
          DocMeTextField(
            controller: controller,
            label: label,
            capitalization: capitalization,
          ),
        ],
      ),
    );
  }
}
