import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../data/days.dart';
import '../../data/medicine_controller.dart';
import '../home/widgets/adherence_ring.dart';
import 'dose_history.dart';
import 'dose_tile.dart';

Future<void> openMedicine(
  BuildContext context,
  MedicineController medicines,
  Medicine medicine,
) => Navigator.of(context).push(
  CupertinoPageRoute<void>(
    builder: (_) => MedicinePage(medicines: medicines, id: medicine.id),
  ),
);

/// How the user is doing with one medicine, and its doses on any recent day.
class MedicinePage extends StatefulWidget {
  const MedicinePage({super.key, required this.medicines, required this.id});

  final MedicineController medicines;
  final String id;

  @override
  State<MedicinePage> createState() => _MedicinePageState();
}

class _MedicinePageState extends State<MedicinePage> {
  /// Days before today of the day on show. Not a date, so that an open page
  /// follows along at midnight.
  int _ago = 0;

  MedicineController get _medicines => widget.medicines;

  Future<void> _stop(Medicine medicine) async {
    final sure = await confirm(
      context,
      title: 'Stop ${medicine.label}?',
      message:
          'It leaves Today, and its history stays in Records. Ask your doctor '
          'before you stop a prescribed medicine.',
      action: 'Stop taking',
    );
    if (sure && mounted) await saved(context, _medicines.stop(medicine));
  }

  Future<void> _delete(Medicine medicine) async {
    final sure = await confirm(
      context,
      title: 'Delete ${medicine.label}?',
      message: 'This also deletes every dose you logged for it.',
      action: 'Delete',
    );
    if (!sure || !mounted) return;
    final navigator = Navigator.of(context);
    if (await saved(context, _medicines.remove(medicine)) && mounted) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _medicines,
    builder: (context, _) {
      final medicine = _medicines.byId(widget.id);
      return DetailPage(
        title: medicine?.name ?? 'Medicine',
        // Null only while the page closes after a delete.
        children: medicine == null ? const [] : _content(context, medicine),
      );
    },
  );

  List<Widget> _content(BuildContext context, Medicine medicine) {
    final days = lastDays(_medicines.now, MedicineController.historyDays);
    final day = days[days.length - 1 - _ago];
    final doses = _medicines.dosesOn(day, medicine: medicine);

    return [
      _summary(context, medicine),
      const SectionHeader('Last ${MedicineController.historyDays} days'),
      ContentCard(
        child: DoseHistory(
          medicine: medicine,
          medicines: _medicines,
          selected: day,
          onSelected: (picked) =>
              setState(() => _ago = days.length - 1 - days.indexOf(picked)),
        ),
      ),
      SectionHeader(
        formatRecentDay(day, _medicines.now),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _arrow(
              context,
              CupertinoIcons.chevron_back,
              'Previous day',
              _ago < days.length - 1 ? 1 : null,
            ),
            _arrow(
              context,
              CupertinoIcons.chevron_forward,
              'Next day',
              _ago > 0 ? -1 : null,
            ),
          ],
        ),
      ),
      if (doses.isEmpty)
        const ContentCard(child: Text('No doses on this day.'))
      else
        ContentGroup(
          children: [
            for (final dose in doses)
              DoseTile(dose: dose, medicines: _medicines),
          ],
        ),
      const SizedBox(height: 28),
      if (medicine.stoppedAt == null) ...[
        DocMeButton.quiet(
          context,
          label: 'Stop taking it',
          onTap: () => _stop(medicine),
        ),
        const SizedBox(height: 12),
      ],
      DocMeButton.quiet(
        context,
        label: 'Delete',
        icon: CupertinoIcons.trash,
        onTap: () => _delete(medicine),
      ),
    ];
  }

  Widget _arrow(BuildContext context, IconData icon, String label, int? step) =>
      Pressable(
        semanticLabel: label,
        onTap: step == null
            ? null
            : () => setState(
                // Two quick taps can both arrive before the page rebuilds.
                () => _ago = (_ago + step).clamp(
                  0,
                  MedicineController.historyDays - 1,
                ),
              ),
        child: SizedBox.square(
          dimension: 44,
          child: Icon(icon, size: 18, color: DocMeTokens.of(context).ink),
        ),
      );

  Widget _summary(BuildContext context, Medicine medicine) {
    final tokens = DocMeTokens.of(context);
    final (:taken, :due) = _medicines.adherence(medicine: medicine);
    return ContentCard(
      child: Row(
        spacing: 18,
        children: [
          if (due > 0) AdherenceRing(value: taken / due),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  medicine.label,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.5,
                    color: tokens.ink,
                  ),
                ),
                Text(
                  [
                    if (medicine.dosage.isNotEmpty) medicine.dosage,
                    if (medicine.stoppedAt case final stopped?)
                      'Stopped ${formatDay(stopped)}',
                    due == 0
                        ? 'No doses due yet'
                        : '$taken of $due doses taken in '
                              '${MedicineController.historyDays} days',
                  ].join('\n'),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: tokens.inkMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
