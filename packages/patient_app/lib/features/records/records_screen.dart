import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../app/result_builder.dart';
import '../../data/backend.dart';
import '../../data/medicine_controller.dart';
import '../medicines/add_medicine_page.dart';
import '../medicines/medicine_page.dart';
import 'history.dart';

/// Everything in the medical file by kind, and where it is added. The file as a
/// whole is in Profile.
class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key, required this.account});

  final Account account;

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  static const _medicines = 'Medicines';
  static const _visits = 'Visits';

  String _filter = _medicines;

  @override
  Widget build(BuildContext context) {
    return DocMePage(
      children: [
        ChoiceChips(
          options: [
            _medicines,
            for (final kind in HistoryKind.values) kind.plural,
            _visits,
          ],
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
          ListenableBuilder(
            listenable: widget.account.record,
            builder: (context, _) => _historyList(context),
          ),
      ],
    );
  }

  Widget _historyList(BuildContext context) {
    final record = widget.account.record;
    final failure = record.failure;
    if (!record.isLoaded) {
      return failure == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CupertinoActivityIndicator(),
            )
          : LoadFailure(failure: failure, onRetry: widget.account.refresh);
    }
    if (_filter == _visits) {
      return record.visits.isEmpty
          ? const EmptyState(
              icon: CupertinoIcons.calendar,
              title: 'No visits yet',
              message: 'A visit shows here once the clinic marks it as done.',
            )
          : Padding(
              padding: const EdgeInsets.only(top: 20),
              child: VisitGroup(record.visits),
            );
    }
    final kind = HistoryKind.values.firstWhere((k) => k.plural == _filter);
    final entries = record.history(kind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.isEmpty)
          EmptyState(
            icon: kind.icon,
            title: 'Nothing here yet',
            message: 'What you add shows in your medical file, in Profile.',
          )
        else ...[
          SectionHeader(kind.plural, trailing: Text('${entries.length}')),
          HistoryGroup(entries, record: record),
          const SizedBox(height: 16),
        ],
        DocMeButton(
          label: kind.addLabel,
          icon: CupertinoIcons.add,
          onTap: () => Navigator.of(context).push(
            CupertinoPageRoute<void>(
              builder: (_) => AddHistoryPage(record: record, kind: kind),
            ),
          ),
        ),
      ],
    );
  }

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
