import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../data/days.dart';
import '../../data/medicine_controller.dart';
import '../../data/photo_reader.dart';
import 'add_medicine_page.dart';
import 'medicine_page.dart';
import 'week_bars.dart';

/// Every medicine the user takes, each with its own week and next dose.
class MedicinesSection extends StatelessWidget {
  const MedicinesSection({
    super.key,
    required this.medicines,
    required this.photos,
  });

  final MedicineController medicines;
  final PhotoReader photos;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Your medicines',
          trailing: _AddButton(
            onTap: () => addMedicine(context, medicines, photos),
          ),
        ),
        ContentGroup(
          children: [
            for (final medicine in medicines.medicines)
              _MedicineTile(medicine: medicine, medicines: medicines),
          ],
        ),
      ],
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    semanticLabel: 'Add a medicine',
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Text(
        'Add',
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: DocMeTokens.of(context).accent(DocMeAccent.primary),
        ),
      ),
    ),
  );
}

class _MedicineTile extends StatelessWidget {
  const _MedicineTile({required this.medicine, required this.medicines});

  final Medicine medicine;
  final MedicineController medicines;

  @override
  Widget build(BuildContext context) => ContentTile(
    icon: CupertinoIcons.capsule_fill,
    accent: DocMeAccent.medication,
    title: medicine.label,
    subtitle: _progress(context),
    trailing: SizedBox(
      width: 88,
      child: WeekBars(
        days: lastDays(medicines.now, 7),
        shareOf: (day) => medicines.shareTaken(day, medicine: medicine),
        semanticLabel: 'Last 7 days',
        height: 24,
      ),
    ),
    onTap: () => openMedicine(context, medicines, medicine),
  );

  String _progress(BuildContext context) {
    final today = medicines.dosesOn(medicines.now, medicine: medicine);
    final next = today.where((d) => d.isPending).firstOrNull;
    final taken = today.where((d) => d.isTaken).length;
    if (today.isEmpty) {
      return 'Starts tomorrow at ${formatClock(context, medicine.times.first)}';
    }
    return [
      '$taken of ${today.length} taken today',
      if (next != null)
        '${next.dueAt.isAfter(medicines.now) ? 'Next' : 'Due'} at '
            '${formatTime(context, next.dueAt)}',
    ].join('\n');
  }
}
