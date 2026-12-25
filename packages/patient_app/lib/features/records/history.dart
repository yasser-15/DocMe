import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../app/text_field.dart';
import '../../data/record_controller.dart';

extension HistoryKindInfo on HistoryKind {
  String get plural => switch (this) {
    HistoryKind.condition => 'Conditions',
    HistoryKind.allergy => 'Allergies',
    HistoryKind.operation => 'Operations',
    HistoryKind.vaccination => 'Vaccinations',
  };

  String get addLabel => switch (this) {
    HistoryKind.condition => 'Add a condition',
    HistoryKind.allergy => 'Add an allergy',
    HistoryKind.operation => 'Add an operation',
    HistoryKind.vaccination => 'Add a vaccination',
  };

  String get example => switch (this) {
    HistoryKind.condition => 'Name, such as asthma',
    HistoryKind.allergy => 'Allergic to, such as penicillin',
    HistoryKind.operation => 'Operation, such as appendix removed',
    HistoryKind.vaccination => 'Vaccine, such as tetanus',
  };

  IconData get icon => switch (this) {
    HistoryKind.condition => CupertinoIcons.heart_fill,
    HistoryKind.allergy => CupertinoIcons.exclamationmark_triangle_fill,
    HistoryKind.operation => CupertinoIcons.bandage_fill,
    HistoryKind.vaccination => CupertinoIcons.checkmark_shield_fill,
  };

  DocMeAccent get accent => switch (this) {
    HistoryKind.condition => DocMeAccent.primary,
    HistoryKind.allergy => DocMeAccent.emergency,
    HistoryKind.operation => DocMeAccent.info,
    HistoryKind.vaccination => DocMeAccent.neutral,
  };
}

/// [entries] can be deleted when [record] is given.
class HistoryGroup extends StatelessWidget {
  const HistoryGroup(this.entries, {super.key, this.record});

  final List<HistoryEntry> entries;
  final RecordController? record;

  Future<void> _delete(
    BuildContext context,
    RecordController record,
    HistoryEntry entry,
  ) async {
    final sure = await confirm(
      context,
      title: 'Delete ${entry.title}?',
      message: 'It will be removed from your medical history.',
      action: 'Delete',
    );
    if (sure && context.mounted) await saved(context, record.remove(entry));
  }

  @override
  Widget build(BuildContext context) => ContentGroup(
    children: [
      for (final entry in entries)
        ContentTile(
          icon: entry.kind.icon,
          accent: entry.kind.accent,
          title: entry.title,
          subtitle: [
            entry.year == null ? 'Year not known' : '${entry.year}',
            if (entry.notes.isNotEmpty) entry.notes,
          ].join(', '),
          trailing: switch (record) {
            null => null,
            final record => Pressable(
              semanticLabel: 'Delete ${entry.title}',
              onTap: () => _delete(context, record, entry),
              child: SizedBox.square(
                dimension: 44,
                child: Icon(
                  CupertinoIcons.trash,
                  size: 16,
                  color: DocMeTokens.of(context).inkMuted,
                ),
              ),
            ),
          },
        ),
    ],
  );
}

class VisitGroup extends StatelessWidget {
  const VisitGroup(this.visits, {super.key});

  final List<Appointment> visits;

  @override
  Widget build(BuildContext context) => ContentGroup(
    children: [
      for (final visit in visits)
        ContentTile(
          icon: CupertinoIcons.checkmark_seal_fill,
          accent: DocMeAccent.primary,
          title: visit.providerName ?? visit.title,
          subtitle:
              '${formatDate(visit.startsAt!)}, '
              '${visit.specialtyName ?? visit.title}',
        ),
    ],
  );
}

class AddHistoryPage extends StatefulWidget {
  const AddHistoryPage({super.key, required this.record, required this.kind});

  final RecordController record;
  final HistoryKind kind;

  @override
  State<AddHistoryPage> createState() => _AddHistoryPageState();
}

class _AddHistoryPageState extends State<AddHistoryPage> {
  final _title = TextEditingController();
  final _year = TextEditingController();
  final _notes = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _year.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final yearText = _year.text.trim();
    final year = int.tryParse(yearText);
    final thisYear = widget.record.now.year;
    final problem = _title.text.trim().isEmpty
        ? 'Enter a name.'
        : yearText.isNotEmpty &&
              (year == null || year < 1900 || year > thisYear)
        ? 'Enter a year from 1900 to $thisYear, or leave it empty.'
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final failure = await widget.record.add(
      kind: widget.kind,
      title: _title.text.trim(),
      notes: _notes.text.trim(),
      year: year,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = failure?.message;
    });
    if (failure == null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return DetailPage(
      title: widget.kind.addLabel,
      actionBar: SizedBox(
        width: double.infinity,
        child: DocMeButton(
          label: _busy ? 'Saving…' : 'Save',
          onTap: _busy ? null : _save,
        ),
      ),
      children: [
        DocMeTextField(
          controller: _title,
          label: widget.kind.example,
          capitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: 12),
        DocMeTextField(
          controller: _year,
          label: 'Year, if you know it',
          keyboard: TextInputType.number,
        ),
        const SizedBox(height: 12),
        DocMeTextField(
          controller: _notes,
          label: 'Notes, optional',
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
      ],
    );
  }
}
