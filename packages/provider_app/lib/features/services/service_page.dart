import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';
import '../profile/timezone_picker.dart';
import 'currencies.dart';
import 'opening_times.dart';
import 'start_times.dart';

/// Adds a service or changes one. Closes with true when the list changed.
class ServicePage extends StatefulWidget {
  const ServicePage({
    super.key,
    required this.office,
    this.service,
    this.lastCurrency,
  });

  final Office office;

  /// Null to add one.
  final OwnService? service;

  /// Of another service.
  final String? lastCurrency;

  @override
  State<ServicePage> createState() => _ServicePageState();
}

class _ServicePageState extends State<ServicePage> {
  late final _service = widget.service;
  late final _offering = _service?.offering;
  late final _name = TextEditingController(text: _offering?.name);
  late final _description = TextEditingController(text: _offering?.description);
  late final _price = TextEditingController(
    text: switch (_offering?.price) {
      null => '',
      final price when price == price.roundToDouble() => price.toStringAsFixed(
        0,
      ),
      final price => price.toStringAsFixed(2),
    },
  );
  late final _currency = TextEditingController(
    text: _offering?.currency ?? widget.lastCurrency,
  );
  late final _minutes = TextEditingController(
    text: '${_offering?.durationMin ?? 30}',
  );
  late VisitMode _mode = _offering?.visitMode ?? VisitMode.inPerson;
  late bool _published = _service?.isPublished ?? true;
  late List<OpeningTime> _times = _service?.openingTimes ?? const [];
  String? _problem;

  Office get _office => widget.office;

  @override
  void initState() {
    super.initState();
    if (_currency.text.isEmpty) _guessCurrency();
  }

  @override
  void dispose() {
    for (final field in [_name, _description, _price, _currency, _minutes]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _guessCurrency() async {
    final profile = await _office.profiles.load(_office.session);
    if (!mounted || _currency.text.isNotEmpty) return;
    if (profile case Ok(:final value)) {
      _currency.text = currencyOf(value.country);
    }
  }

  int? get _duration => switch (int.tryParse(_minutes.text.trim())) {
    final int minutes when minutes >= 5 && minutes <= 480 => minutes,
    _ => null,
  };

  Future<void> _save() async {
    final name = _name.text.trim();
    final price = _price.text.trim().replaceAll(',', '.');
    final currency = _currency.text.trim().toUpperCase();
    final duration = _duration;
    final problem = name.isEmpty
        ? 'Give the service a name, such as First visit.'
        : !RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(price)
        ? 'Write the price as a number, such as 60 or 60.50.'
        : !RegExp(r'^[A-Z]{3}$').hasMatch(currency)
        ? 'Write the currency as three letters, such as EUR.'
        : duration == null
        ? 'Write the length in minutes, from 5 to 480.'
        : null;
    setState(() => _problem = problem);
    if (problem != null) return;

    final result = await _office.provider.saveService(_office.session, {
      'name': name,
      'description': _description.text.trim(),
      'visit_mode': _mode.toDb,
      'price': price,
      'currency': currency,
      'duration_min': duration,
      'is_published': _published,
      'opening_times': [
        for (final time in _times) {'weekday': time.weekday, 'time': time.time},
      ],
    }, id: _offering?.id);
    if (!mounted) return;
    switch (result) {
      case Ok():
        Navigator.of(context).pop(true);
      case Err(:final failure):
        setState(() => _problem = failure.message);
    }
  }

  Future<void> _delete(String id) async {
    final sure = await confirm(
      context,
      title: 'Delete this service?',
      message: 'Patients can no longer book it.',
      action: 'Delete',
    );
    if (!sure) return;
    final result = await _office.provider.deleteService(_office.session, id);
    if (!mounted) return;
    switch (result) {
      case Ok():
        Navigator.of(context).pop(true);
      case Err(:final failure) when failure.kind == DocMeFailureKind.conflict:
        await _offerToHide(id);
      case Err(:final failure):
        setState(() => _problem = failure.message);
    }
  }

  Future<void> _offerToHide(String id) async {
    final hide = await confirm(
      context,
      title: 'Hide it instead?',
      message:
          'Patients have booked this service, so it cannot be deleted. Hidden, '
          'nobody can book it any more. Visits already booked stay.',
      action: 'Hide it',
      isDestructive: false,
    );
    if (!hide) return;
    final result = await _office.provider.saveService(_office.session, {
      'is_published': false,
    }, id: id);
    if (!mounted) return;
    switch (result) {
      case Ok():
        Navigator.of(context).pop(true);
      case Err(:final failure):
        setState(() => _problem = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _offering?.id;
    final timezone = _office.account.value?.profile?.timezone;
    return DetailPage(
      title: id == null ? 'New service' : 'Service',
      actionBar: SaveBar(label: 'Save', problem: _problem, onTap: _save),
      children: [
        LabeledField(
          controller: _name,
          label: 'Name',
          hint: 'Such as First visit',
          capitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: 14),
        LabeledField(
          controller: _description,
          label: 'Description, if you like',
          hint: 'What happens, and what to bring',
          capitalization: TextCapitalization.sentences,
          maxLines: 6,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in VisitMode.values)
              SelectChip(
                label: mode.label,
                selected: mode == _mode,
                onTap: () => setState(() => _mode = mode),
              ),
          ],
        ),
        const SizedBox(height: 14),
        AdaptiveGrid(
          minItemWidth: 200,
          children: [
            LabeledField(
              controller: _price,
              label: 'Price',
              hint: 'Such as 60',
              keyboard: const TextInputType.numberWithOptions(decimal: true),
            ),
            LabeledField(
              controller: _currency,
              label: 'Currency',
              hint: 'Such as EUR',
              capitalization: TextCapitalization.characters,
            ),
            LabeledField(
              controller: _minutes,
              label: 'Length in minutes',
              keyboard: TextInputType.number,
            ),
          ],
        ),
        const SizedBox(height: 18),
        LabeledSwitch(
          title: 'Visible to patients',
          message: _published && _times.isEmpty
              ? 'Nobody can book it until it has opening times.'
              : null,
          value: _published,
          onChanged: (value) => setState(() => _published = value),
        ),
        const SectionHeader('Opening times'),
        if (timezone != null)
          MutedText(
            'The times a visit can start, in the time zone '
            '${timezoneLabel(timezone)}. You can change the time zone in your '
            'profile.',
          ),
        const SizedBox(height: 14),
        OpeningTimesEditor(
          times: _times,
          duration: () => _duration,
          onChanged: (times) => setState(() => _times = sorted(times)),
        ),
        if (id != null) ...[
          const SizedBox(height: 32),
          WaitButton(
            label: 'Delete this service',
            quiet: true,
            icon: CupertinoIcons.trash,
            onTap: () => _delete(id),
          ),
        ],
      ],
    );
  }
}
