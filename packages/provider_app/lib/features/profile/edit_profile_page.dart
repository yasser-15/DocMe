import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../data/backend.dart';
import '../connections/browser.dart';
import '../connections/parts.dart';
import 'choose_page.dart';
import 'timezone_picker.dart';

class EditProfilePage extends StatefulWidget {
  const EditProfilePage({
    super.key,
    required this.office,
    required this.profile,
  });

  final Office office;
  final OwnProfile profile;

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  static const _placeProblem =
      'Write the place on the map as two numbers: a latitude from -90 to 90 '
      'and a longitude from -180 to 180.';

  late final _before = widget.profile.provider;
  late final _name = TextEditingController(text: _before.fullName);
  late final _clinic = TextEditingController(text: _before.clinic);
  late final _bio = TextEditingController(text: _before.bio);
  late final _years = TextEditingController(text: '${_before.yearsExperience}');
  late final _phone = TextEditingController(text: _before.phone);
  late final _address = TextEditingController(text: _before.address);
  late final _city = TextEditingController(text: _before.city);
  late final _region = TextEditingController(text: _before.region);
  late final _latitude = TextEditingController(
    text: _before.latitude?.toString(),
  );
  late final _longitude = TextEditingController(
    text: _before.longitude?.toString(),
  );
  final _language = TextEditingController();

  late List<String> _languages = _before.languages;
  late String _specialtyId = widget.profile.specialtyId;
  late String _specialty = _before.specialty ?? '';
  late String _timezone = widget.profile.timezone;
  String? _problem;

  @override
  void dispose() {
    for (final field in [
      _name,
      _clinic,
      _bio,
      _years,
      _phone,
      _address,
      _city,
      _region,
      _latitude,
      _longitude,
      _language,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _addLanguage() {
    final language = _language.text.trim();
    if (language.isEmpty) return;
    final known = _languages.any(
      (l) => l.toLowerCase() == language.toLowerCase(),
    );
    setState(() {
      if (!known) _languages = [..._languages, language];
      _language.clear();
    });
  }

  Future<void> _pickSpecialty() async {
    final office = widget.office;
    final picked = await chooseFrom(
      context,
      title: 'Specialty',
      selected: _specialty,
      load: () => office.provider.specialties(office.session),
      label: (specialty) => specialty.name,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _specialtyId = picked.id;
      _specialty = picked.name;
    });
  }

  Future<void> _pickTimezone() async {
    final picked = await showTimezonePicker(context, _timezone);
    if (picked != null && mounted) setState(() => _timezone = picked);
  }

  /// Null when it is not a number from -[limit] to [limit].
  static double? _coordinate(TextEditingController field, double limit) {
    final value = double.tryParse(field.text.trim().replaceAll(',', '.'));
    return value != null && value.abs() <= limit ? value : null;
  }

  Future<void> _checkPlace() async {
    final latitude = _coordinate(_latitude, 90);
    final longitude = _coordinate(_longitude, 180);
    final isPlace = latitude != null && longitude != null;
    setState(() => _problem = isPlace ? null : _placeProblem);
    if (isPlace) await openLink(context, mapPoint(latitude, longitude));
  }

  Future<void> _save() async {
    // Typed, but not added yet.
    _addLanguage();
    String text(TextEditingController field) => field.text.trim();
    final years = int.tryParse(text(_years).isEmpty ? '0' : text(_years));
    final latitude = _coordinate(_latitude, 90);
    final longitude = _coordinate(_longitude, 180);
    final noPlace = text(_latitude).isEmpty && text(_longitude).isEmpty;
    final problem = text(_name).isEmpty
        ? 'Fill in your name.'
        : text(_clinic).isEmpty
        ? 'Fill in the name of the clinic.'
        : years == null || years < 0 || years > 80
        ? 'Write the years of experience as a number, such as 12.'
        : !noPlace && (latitude == null || longitude == null)
        ? _placeProblem
        : null;
    setState(() => _problem = problem);
    if (problem != null) return;

    final changes = <String, Object?>{
      for (final (key, field, before) in [
        ('full_name', _name, _before.fullName),
        ('clinic', _clinic, _before.clinic),
        ('bio', _bio, _before.bio),
        ('phone', _phone, _before.phone),
        ('address', _address, _before.address),
        ('city', _city, _before.city),
        ('region', _region, _before.region),
      ])
        if (text(field) != (before ?? '')) key: text(field),
      if (_specialtyId != widget.profile.specialtyId)
        'specialty_id': _specialtyId,
      if (years != _before.yearsExperience) 'years_experience': years,
      if (!listEquals(_languages, _before.languages)) 'languages': _languages,
      if (_timezone != widget.profile.timezone) 'timezone': _timezone,
      if (latitude != _before.latitude || longitude != _before.longitude) ...{
        'latitude': latitude,
        'longitude': longitude,
      },
    };
    final failure = changes.isEmpty
        ? null
        : await widget.office.saveProfile(changes);
    if (!mounted) return;
    if (failure == null) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) => DetailPage(
    title: 'Edit profile',
    actionBar: SaveBar(label: 'Save', problem: _problem, onTap: _save),
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          LabeledField(
            controller: _name,
            label: 'Name',
            hint: 'Such as Dr. Ann Example',
            capitalization: TextCapitalization.words,
          ),
          ContentGroup(
            children: [
              ContentTile(
                icon: CupertinoIcons.heart_fill,
                accent: DocMeAccent.primary,
                title: _specialty,
                subtitle: 'Specialty',
                onTap: _pickSpecialty,
              ),
            ],
          ),
          LabeledField(
            controller: _clinic,
            label: 'Clinic',
            capitalization: TextCapitalization.words,
          ),
          LabeledField(
            controller: _bio,
            label: 'About you',
            hint: 'What you treat and how you work',
            capitalization: TextCapitalization.sentences,
            maxLines: 8,
          ),
          LabeledField(
            controller: _years,
            label: 'Years of experience',
            keyboard: TextInputType.number,
          ),
        ],
      ),
      const SectionHeader('Languages'),
      if (_languages.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final language in _languages)
                RemovableChip(
                  label: language,
                  semanticLabel: 'Remove $language',
                  onRemove: () => setState(
                    () => _languages = [
                      for (final l in _languages)
                        if (l != language) l,
                    ],
                  ),
                ),
            ],
          ),
        ),
      LabeledField(
        controller: _language,
        label: 'Another language you speak with patients',
        capitalization: TextCapitalization.words,
        onSubmitted: _addLanguage,
      ),
      const SizedBox(height: 12),
      DocMeButton.quiet(
        context,
        label: 'Add this language',
        icon: CupertinoIcons.add,
        onTap: _addLanguage,
      ),
      const SectionHeader('Where patients find you'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          LabeledField(
            controller: _phone,
            label: 'Phone of the clinic',
            hint: 'With the country code, such as +212…',
            keyboard: TextInputType.phone,
          ),
          LabeledField(
            controller: _address,
            label: 'Address',
            capitalization: TextCapitalization.words,
          ),
          LabeledField(
            controller: _city,
            label: 'City',
            capitalization: TextCapitalization.words,
          ),
          LabeledField(
            controller: _region,
            label: 'Region',
            capitalization: TextCapitalization.words,
          ),
          ContentGroup(
            children: [
              ContentTile(
                icon: CupertinoIcons.clock_fill,
                accent: DocMeAccent.info,
                title: timezoneLabel(_timezone),
                subtitle: 'Time zone of your opening times',
                onTap: _pickTimezone,
              ),
            ],
          ),
        ],
      ),
      const SectionHeader('Place on the map'),
      const MutedText(
        'Patients see how far away you are. Google Business fills this in when '
        'you take over your details from it. You can also copy the two numbers '
        'from any map.',
      ),
      const SizedBox(height: 14),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          LabeledField(
            controller: _latitude,
            label: 'Latitude',
            hint: 'Such as 33.5731',
          ),
          LabeledField(
            controller: _longitude,
            label: 'Longitude',
            hint: 'Such as -7.5898',
          ),
          DocMeButton.quiet(
            context,
            label: 'Check on OpenStreetMap',
            icon: CupertinoIcons.map,
            onTap: _checkPlace,
          ),
        ],
      ),
    ],
  );
}

Uri mapPoint(double latitude, double longitude) => Uri.parse(
  'https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude'
  '#map=18/$latitude/$longitude',
);
