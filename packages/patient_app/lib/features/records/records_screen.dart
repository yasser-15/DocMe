import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../app/result_builder.dart';
import '../../app/sample_data_note.dart';
import '../../data/backend.dart';
import '../../data/health_controller.dart';
import '../../data/medicine_controller.dart';
import '../health/health_section.dart';
import '../medicines/add_medicine_page.dart';
import '../medicines/medicine_page.dart';

/// The health vault.
///
/// Every item carries a provenance badge so the user can always tell whether a
/// record was entered by them, written by a clinician, or synced from a health
/// app. On a medical record that is the difference between a symptom report and
/// a diagnosis.
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key, required this.account, required this.health});

  final Account account;
  final HealthController health;

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  static const _medicines = 'Medicines';

  String _filter = _records.keys.first;

  static const _records = <String, List<_Record>>{
    'Conditions': [
      _Record(
        'Hypertension',
        'Diagnosed 2021 by Dr. Amara Osei',
        _Source.provider,
      ),
      _Record(
        'Type 2 diabetes',
        'Diagnosed 2023 by Dr. Amara Osei',
        _Source.provider,
      ),
      _Record('Seasonal allergic rhinitis', 'Reported by you', _Source.manual),
    ],
    'Allergies': [
      _Record('Penicillin', 'Hives, reported 2019', _Source.manual),
      _Record('Peanuts', 'Anaphylaxis, reported 2015', _Source.healthPlatform),
    ],
    'Visits': [
      _Record(
        'Dr. Amara Osei',
        'Cardiology, notes published',
        _Source.provider,
      ),
      _Record(
        'Dr. Ravi Menon',
        'Dermatology, notes published',
        _Source.provider,
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    return DocMePage(
      children: [
        ChoiceChips(
          options: [_medicines, ..._records.keys],
          selected: _filter,
          onSelected: (f) => setState(() => _filter = f),
        ),
        if (_filter == _medicines)
          ListenableBuilder(
            listenable: widget.account.medicines,
            builder: (context, _) =>
                _medicineList(context, widget.account.medicines),
          )
        else
          ..._examples(_records[_filter]!),
        const SizedBox(height: 28),
        HealthLinkCard(widget.health),
      ],
    );
  }

  List<Widget> _examples(List<_Record> records) => [
    const SizedBox(height: 14),
    const SampleDataNote(
      'Example records. Adding your own isn’t available yet.',
    ),
    SectionHeader(_filter, trailing: Text('${records.length}')),
    ContentGroup(
      children: [
        for (final r in records)
          ContentTile(
            icon: r.source.icon,
            accent: r.source.accent,
            title: r.title,
            subtitle: r.subtitle,
            trailing: StatusBadge(r.source.label, accent: r.source.accent),
          ),
      ],
    ),
    const SizedBox(height: 16),
    DocMeButton(
      label: 'Add a record',
      icon: CupertinoIcons.add,
      onTap: () => showNotAvailable(
        context,
        title: 'Adding records isn’t available yet',
        message: 'You’ll be able to enter your own records here.',
      ),
    ),
  ];

  Widget _medicineList(BuildContext context, MedicineController medicines) {
    final failure = medicines.failure;
    if (!medicines.isLoaded) {
      return failure == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CupertinoActivityIndicator(),
            )
          : LoadFailure(failure: failure, onRetry: widget.account.refresh);
    }
    final current = medicines.medicines;
    final stopped = medicines.stopped;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (current.isEmpty && stopped.isEmpty)
          const EmptyState(
            icon: CupertinoIcons.capsule,
            title: 'No medicines yet',
            message: 'Add what you take to keep track of every dose.',
          ),
        for (final (title, list) in [
          ('You take', current),
          ('You used to take', stopped),
        ])
          if (list.isNotEmpty) ...[
            SectionHeader(title, trailing: Text('${list.length}')),
            ContentGroup(
              children: [
                for (final medicine in list)
                  ContentTile(
                    icon: CupertinoIcons.capsule_fill,
                    accent: medicine.stoppedAt == null
                        ? DocMeAccent.medication
                        : DocMeAccent.neutral,
                    title: medicine.label,
                    subtitle: medicine.stoppedAt == null
                        ? medicine.times
                              .map((t) => formatClock(context, t))
                              .join(', ')
                        : 'Stopped ${formatDay(medicine.stoppedAt!)}',
                    onTap: () => openMedicine(context, medicines, medicine),
                  ),
              ],
            ),
          ],
        const SizedBox(height: 16),
        DocMeButton(
          label: 'Add a medicine',
          icon: CupertinoIcons.add,
          onTap: () => addMedicine(context, medicines, widget.account.photos),
        ),
      ],
    );
  }
}

enum _Source {
  manual('Added by you', DocMeAccent.neutral, CupertinoIcons.person_fill),
  provider(
    'Clinician',
    DocMeAccent.primary,
    CupertinoIcons.checkmark_seal_fill,
  ),
  healthPlatform('Health app', DocMeAccent.info, CupertinoIcons.heart_fill);

  const _Source(this.label, this.accent, this.icon);
  final String label;
  final DocMeAccent accent;
  final IconData icon;
}

class _Record {
  const _Record(this.title, this.subtitle, this.source);

  final String title;
  final String subtitle;
  final _Source source;
}
