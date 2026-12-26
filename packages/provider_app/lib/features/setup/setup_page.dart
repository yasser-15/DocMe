import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/device_timezone.dart';
import '../../app/plain_page.dart';
import '../../data/backend.dart';
import '../connections/parts.dart';
import '../profile/choose_page.dart';
import '../profile/timezone_picker.dart';

/// Asks a new doctor for the least a profile needs. The app opens once it is
/// saved.
class SetupPage extends StatefulWidget {
  const SetupPage({super.key, required this.office});

  final Office office;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  final _name = TextEditingController();
  final _clinic = TextEditingController();
  final _city = TextEditingController();
  final _phone = TextEditingController();
  Specialty? _specialty;
  String? _timezone;
  String? _problem;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  @override
  void dispose() {
    for (final field in [_name, _clinic, _city, _phone]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _prefill() async {
    final office = widget.office;
    final (profile, timezone) = await (
      office.profiles.load(office.session),
      deviceTimezone(),
    ).wait;
    if (!mounted) return;
    if (_name.text.isEmpty) {
      _name.text = profile.valueOrNull?.fullName ?? '';
    }
    setState(() => _timezone ??= timezone);
  }

  Future<void> _pickSpecialty() async {
    final office = widget.office;
    final picked = await chooseFrom(
      context,
      title: 'Specialty',
      selected: _specialty?.name ?? '',
      load: () => office.provider.specialties(office.session),
      label: (specialty) => specialty.name,
    );
    if (picked != null && mounted) setState(() => _specialty = picked);
  }

  Future<void> _pickTimezone() async {
    final picked = await showTimezonePicker(context, _timezone ?? '');
    if (picked != null && mounted) setState(() => _timezone = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final clinic = _clinic.text.trim();
    final specialty = _specialty;
    final timezone = _timezone;
    final problem = name.isEmpty
        ? 'Fill in your name.'
        : specialty == null
        ? 'Choose your specialty.'
        : clinic.isEmpty
        ? 'Fill in the name of the clinic.'
        : timezone == null
        ? 'Choose your time zone.'
        : null;
    setState(() {
      _problem = problem;
      _saving = problem == null;
    });
    if (problem != null) return;
    final failure = await widget.office.saveProfile({
      'full_name': name,
      'specialty_id': specialty!.id,
      'clinic': clinic,
      'city': _city.text.trim(),
      'phone': _phone.text.trim(),
      'timezone': timezone,
    });
    // On success the shell has already replaced this page.
    if (!mounted) return;
    setState(() {
      _saving = false;
      _problem = failure?.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final timezone = _timezone;
    final problem = _problem;
    return PlainPage(
      title: 'Your profile',
      children: [
        const MutedText(
          'This is what patients see. You can change it and add more later.',
        ),
        const SizedBox(height: 20),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            LabeledField(
              controller: _name,
              label: 'Full name',
              hint: 'Such as Dr. Ann Example',
              keyboard: TextInputType.name,
              capitalization: TextCapitalization.words,
            ),
            ContentGroup(
              children: [
                ContentTile(
                  icon: CupertinoIcons.heart_fill,
                  accent: DocMeAccent.primary,
                  title: _specialty?.name ?? 'Choose your specialty',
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
              controller: _city,
              label: 'City (optional)',
              capitalization: TextCapitalization.words,
            ),
            LabeledField(
              controller: _phone,
              label: 'Phone of the clinic (optional)',
              hint: 'With the country code, such as +212…',
              keyboard: TextInputType.phone,
              onSubmitted: _save,
            ),
            ContentGroup(
              children: [
                ContentTile(
                  icon: CupertinoIcons.clock_fill,
                  accent: DocMeAccent.info,
                  title: timezone == null
                      ? 'Choose your time zone'
                      : timezoneLabel(timezone),
                  subtitle: 'Time zone of your opening times',
                  onTap: _pickTimezone,
                ),
              ],
            ),
          ],
        ),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
            child: ProblemText(problem),
          ),
        const SizedBox(height: 20),
        DocMeButton(
          label: _saving ? 'One moment…' : 'Continue',
          onTap: _saving ? null : _save,
        ),
        const SizedBox(height: 12),
        DocMeButton.quiet(
          context,
          label: 'Sign out',
          onTap: widget.office.signOut,
        ),
      ],
    );
  }
}
