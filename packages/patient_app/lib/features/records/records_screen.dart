import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/not_available.dart';
import 'health_platform.dart';

/// The health vault.
///
/// Every item carries a provenance badge so the user can always tell whether a
/// record was entered by them, written by a clinician, or synced from a health
/// app. On a medical record that is the difference between a symptom report and
/// a diagnosis.
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key});

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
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
      _Record(
        'Peanuts',
        'Anaphylaxis, reported 2015',
        _Source.healthPlatform,
      ),
    ],
    'Medications': [
      _Record('Metformin 500 mg', 'Twice daily, 1 refill left', _Source.provider),
      _Record('Amlodipine 5 mg', 'Daily', _Source.provider),
      _Record('Loratadine 10 mg', 'As needed', _Source.healthPlatform),
    ],
    'Visits': [
      _Record('Dr. Amara Osei', 'Cardiology, notes published', _Source.provider),
      _Record(
        'Dr. Ravi Menon',
        'Dermatology, notes published',
        _Source.provider,
      ),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final records = _records[_filter]!;

    return DocMePage(
      children: [
        ChoiceChips(
          options: _records.keys.toList(),
          selected: _filter,
          onSelected: (f) => setState(() => _filter = f),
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
        const SizedBox(height: 28),
        const _SyncStatusCard(),
      ],
    );
  }
}

class _SyncStatusCard extends StatelessWidget {
  const _SyncStatusCard();

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final platform = healthPlatformName;

    return ContentCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          const AccentIcon(
            icon: CupertinoIcons.heart_fill,
            accent: DocMeAccent.emergency,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Health sync not connected',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  platform == null
                      ? 'Open DocMe on your phone to import from Apple Health '
                            'or Health Connect.'
                      : 'Connect $platform to import your vitals and '
                            'medications.',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: tokens.inkMuted,
                  ),
                ),
                if (platform != null) ...[
                  const SizedBox(height: 14),
                  DocMeButton.quiet(
                    context,
                    label: 'Connect',
                    icon: CupertinoIcons.link,
                    onTap: () => showSyncNotAvailable(context, platform),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showSyncNotAvailable(BuildContext context, String platform) =>
    showNotAvailable(
      context,
      title: 'Sync isn’t available yet',
      message: 'DocMe can’t read from $platform yet.',
    );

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
