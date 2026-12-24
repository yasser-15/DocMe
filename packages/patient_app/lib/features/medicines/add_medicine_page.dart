import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../app/photo_card.dart';
import '../../app/text_field.dart';
import '../../data/label.dart';
import '../../data/medicine_controller.dart';
import '../../data/photo_reader.dart';

Future<void> addMedicine(
  BuildContext context,
  MedicineController medicines,
  PhotoReader photos,
) => Navigator.of(context).push(
  CupertinoPageRoute<void>(
    builder: (_) => AddMedicinePage(medicines: medicines, photos: photos),
  ),
);

/// What the medicine is and at what times of day it is taken, typed in or read
/// from a photo.
class AddMedicinePage extends StatefulWidget {
  const AddMedicinePage({
    super.key,
    required this.medicines,
    required this.photos,
  });

  final MedicineController medicines;
  final PhotoReader photos;

  @override
  State<AddMedicinePage> createState() => _AddMedicinePageState();
}

class _AddMedicinePageState extends State<AddMedicinePage> {
  /// The server's limit.
  static const _maxTimes = 12;

  final _name = TextEditingController();
  final _strength = TextEditingController();
  final _dosage = TextEditingController();

  /// `HH:MM`, earliest first.
  List<String> _times = ['08:00'];
  bool _busy = false;
  String? _error;

  ReadPhoto? _photo;

  /// Medicines in the photo that are not saved yet, and the one in the fields.
  List<LabelMedicine> _found = const [];
  LabelMedicine? _current;

  void _onPhoto(ReadPhoto photo) {
    setState(() {
      _photo = photo;
      _found = readLabel(photo.lines);
    });
    if (_found.isNotEmpty) _fill(_found.first);
  }

  void _fill(LabelMedicine medicine) => setState(() {
    _current = medicine;
    _error = null;
    // Saving one that is not taken every day would remind the user to take it
    // too often, so it is not filled in.
    final usable = !medicine.notDaily;
    _name.text = usable ? medicine.name : '';
    _strength.text = usable ? medicine.strength : '';
    _dosage.text = usable ? medicine.dosage : '';
    _times = medicine.times ?? ['08:00'];
  });

  @override
  void dispose() {
    _name.dispose();
    _strength.dispose();
    _dosage.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter the name of the medicine.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await widget.medicines.add(
      name: _name.text.trim(),
      strength: _strength.text.trim(),
      dosage: _dosage.text.trim(),
      times: _times,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure?.message;
    });
    if (failure != null) return;
    _found = [
      for (final medicine in _found)
        if (medicine != _current) medicine,
    ];
    if (_found.isNotEmpty) {
      final next = await confirm(
        context,
        title: 'Saved. Add the next one?',
        message: 'Also in the photo: ${_found.map((m) => m.label).join(', ')}.',
        action: 'Add next',
        keep: 'Done',
        isDestructive: false,
      );
      if (!mounted) return;
      if (next) return _fill(_found.first);
    }
    Navigator.of(context).pop();
  }

  /// What the user has to know about the photo, and whether it is a warning.
  (String, bool) _advice() {
    final current = _current;
    if (_found.isEmpty || current == null) {
      return (
        'No medicine was found in the photo. Try again closer and in good '
            'light, or type it in.',
        false,
      );
    }
    if (current.notDaily) {
      return (
        'The label says ${current.label} is not taken every day. DocMe can '
            'only track medicines taken every day, so it was not filled in.',
        true,
      );
    }
    return (
      [
        'Check every field against the label before you save: photos are not '
            'always read correctly.',
        if (current.asNeeded)
          'The label says to take it only when needed. DocMe expects a dose at '
              'every time below.'
        else if (current.times == null)
          'It doesn’t say how often to take it, so set the times yourself.'
        else
          'The label says how often. Set the hours that suit you.',
      ].join(' '),
      current.asNeeded,
    );
  }

  Widget _adviceText(DocMeTokens tokens) {
    final (text, isWarning) = _advice();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        liveRegion: true,
        child: Text(
          text,
          style: TextStyle(
            fontSize: 15,
            height: 1.35,
            color: isWarning
                ? tokens.accent(DocMeAccent.emergency)
                : tokens.ink,
          ),
        ),
      ),
    );
  }

  /// Changes [time], or adds one when null.
  Future<void> _pickTime([String? time]) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await _showTimePicker(context, time ?? '20:00');
    if (picked == null || !mounted) return;
    setState(
      () => _times = {
        for (final t in _times)
          if (t != time) t,
        picked,
      }.toList()..sort(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return DetailPage(
      title: 'Add a medicine',
      actionBar: SizedBox(
        width: double.infinity,
        child: DocMeButton(
          label: _busy ? 'Saving…' : 'Save',
          onTap: _busy ? null : _save,
        ),
      ),
      children: [
        PhotoCard(
          reader: widget.photos,
          photo: _photo,
          title: 'Fill this in from a photo',
          message: 'Of the bottle, the box or the prescription.',
          onPhoto: _onPhoto,
        ),
        if (_photo != null) ...[
          const SizedBox(height: 14),
          _adviceText(tokens),
          if (_found.length > 1) ...[
            const SizedBox(height: 14),
            ChoiceChips(
              options: [for (final m in _found) m.label],
              selected: _current!.label,
              onSelected: (label) =>
                  _fill(_found.firstWhere((m) => m.label == label)),
            ),
          ],
        ],
        const SizedBox(height: 16),
        DocMeTextField(
          controller: _name,
          label: 'Name, such as Metformin',
          capitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 12),
        DocMeTextField(
          controller: _strength,
          label: 'Strength, such as 500 mg',
        ),
        const SizedBox(height: 12),
        DocMeTextField(
          controller: _dosage,
          label: 'How to take it, such as 1 tablet with food',
          capitalization: TextCapitalization.sentences,
          onSubmitted: () => FocusManager.instance.primaryFocus?.unfocus(),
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
        const SectionHeader('Every day at'),
        ContentGroup(
          children: [
            for (final time in _times)
              ContentTile(
                icon: CupertinoIcons.clock_fill,
                accent: DocMeAccent.medication,
                title: formatClock(context, time),
                subtitle: 'Tap to change',
                onTap: () => _pickTime(time),
                trailing: _times.length == 1
                    ? null
                    : Pressable(
                        semanticLabel: 'Remove ${formatClock(context, time)}',
                        onTap: () => setState(
                          () => _times = [
                            for (final t in _times)
                              if (t != time) t,
                          ],
                        ),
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
        if (_times.length < _maxTimes)
          DocMeButton.quiet(
            context,
            label: 'Add a time',
            icon: CupertinoIcons.add,
            onTap: _pickTime,
          ),
      ],
    );
  }
}

/// The chosen `HH:MM`, or null when closed without choosing.
Future<String?> _showTimePicker(BuildContext context, String initial) {
  final tokens = DocMeTokens.of(context);
  var picked = initial;
  return showCupertinoModalPopup<String>(
    context: context,
    builder: (context) => ColoredBox(
      color: tokens.surface,
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 200,
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.time,
                    use24hFormat: MediaQuery.alwaysUse24HourFormatOf(context),
                    initialDateTime: DateTime.parse('2024-01-01 $initial'),
                    onDateTimeChanged: (value) =>
                        picked = value.toIso8601String().substring(11, 16),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: DocMeButton(
                    label: 'Done',
                    onTap: () => Navigator.of(context).pop(picked),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
