import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../data/backend.dart';
import 'history.dart';
import 'identity_page.dart';

String ageLabel(MedicalFile file, DateTime now) => switch (file.ageOn(now)) {
  0 => 'Under 1 year old',
  1 => '1 year old',
  final age => '$age years old',
};

/// Everything about the patient on one page, for them to show to a doctor.
class MedicalFilePage extends StatelessWidget {
  const MedicalFilePage({super.key, required this.account});

  final Account account;

  Future<void> _remove(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Remove your card details?',
      message:
          'Your name, number and the rest of the card are deleted from DocMe. '
          'Your history and medicines stay.',
      action: 'Remove',
    );
    if (!sure || !context.mounted) return;
    final navigator = Navigator.of(context);
    if (await saved(context, account.record.removeFile())) navigator.pop();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([account.record, account.medicines]),
    builder: (context, _) => DetailPage(
      title: 'Medical file',
      children: switch (account.record.file) {
        // Only while the page closes after the details were removed.
        null => const [],
        final file => _content(context, file),
      },
    ),
  );

  List<Widget> _content(BuildContext context, MedicalFile file) {
    final record = account.record;
    final medicines = account.medicines;
    return [
      _identity(context, file),
      // Allergies come first: they matter most to someone who has to act fast.
      for (final kind in [
        HistoryKind.allergy,
        HistoryKind.condition,
        HistoryKind.operation,
        HistoryKind.vaccination,
      ]) ...[
        SectionHeader(kind.plural),
        if (record.history(kind) case final entries when entries.isNotEmpty)
          HistoryGroup(entries)
        else
          const ContentCard(child: Text('Nothing added.')),
      ],
      for (final (title, list) in [
        ('Medicines now', medicines.medicines),
        ('Medicines before', medicines.stopped),
      ]) ...[
        SectionHeader(title),
        if (!medicines.isLoaded)
          const ContentCard(child: Text('Your medicines could not be loaded.'))
        else if (list.isEmpty)
          const ContentCard(child: Text('Nothing added.'))
        else
          ContentGroup(
            children: [
              for (final medicine in list)
                ContentTile(
                  icon: CupertinoIcons.capsule_fill,
                  accent: medicine.stoppedAt == null
                      ? DocMeAccent.medication
                      : DocMeAccent.neutral,
                  title: medicine.label,
                  subtitle: [
                    if (medicine.dosage.isNotEmpty) medicine.dosage,
                    'In DocMe since ${formatDate(medicine.startedAt)}',
                    if (medicine.stoppedAt case final stopped?)
                      'stopped ${formatDate(stopped)}',
                  ].join(', '),
                ),
            ],
          ),
      ],
      const SectionHeader('Visits'),
      if (record.visits.isEmpty)
        const ContentCard(child: Text('No completed visits yet.'))
      else
        VisitGroup(record.visits),
      const SizedBox(height: 28),
      DocMeButton.quiet(
        context,
        label: 'Change card details',
        icon: CupertinoIcons.pencil,
        onTap: () => editIdentity(context, record, account.photos),
      ),
      const SizedBox(height: 12),
      DocMeButton.quiet(
        context,
        label: 'Remove card details',
        icon: CupertinoIcons.trash,
        onTap: () => _remove(context),
      ),
    ];
  }

  Widget _identity(BuildContext context, MedicalFile file) {
    final tokens = DocMeTokens.of(context);
    final expired = file.cardExpiresOn?.isBefore(
      account.record.now.subtract(const Duration(days: 1)),
    );
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(
            file.fullName,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.6,
              color: tokens.ink,
            ),
          ),
          for (final (label, value) in [
            ('Identity number', '${file.idNumber} (${file.country})'),
            ('Age', ageLabel(file, account.record.now)),
            ('Date of birth', formatDate(file.birthDate)),
            ('Sex', file.sex?.label ?? ''),
            ('Place of birth', file.birthPlace),
            ('Address', file.address),
            ('Father', file.fatherName),
            ('Mother', file.motherName),
            if (file.cardExpiresOn case final day?)
              (
                expired! ? 'Card expired on' : 'Card valid until',
                formatDate(day),
              ),
          ])
            if (value.isNotEmpty)
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      label,
                      style: TextStyle(fontSize: 13, color: tokens.inkMuted),
                    ),
                    Text(
                      value,
                      style: TextStyle(fontSize: 16, color: tokens.ink),
                    ),
                  ],
                ),
              ),
          Text(
            'Entered by the patient. Not checked by a doctor or the state.',
            style: TextStyle(fontSize: 13, color: tokens.inkMuted),
          ),
        ],
      ),
    );
  }
}
