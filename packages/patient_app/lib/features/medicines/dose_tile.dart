import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../data/medicine_controller.dart';

/// One dose, with buttons to say what happened to it or to take that back.
class DoseTile extends StatelessWidget {
  const DoseTile({
    super.key,
    required this.dose,
    required this.medicines,
    this.title,
  });

  final Dose dose;
  final MedicineController medicines;

  /// Defaults to the time, for lists of a single medicine.
  final String? title;

  @override
  Widget build(BuildContext context) {
    final time = formatTime(context, dose.dueAt);
    final state = dose.isTaken
        ? 'taken'
        : dose.isSkipped
        ? 'skipped'
        : medicines.isMissed(dose)
        ? 'not logged'
        : dose.dueAt.isAfter(medicines.now)
        ? 'to come'
        : 'due';
    final name = title ?? time;

    void log({required bool skipped}) =>
        saved(context, medicines.log(dose, skipped: skipped));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ContentTile(
          icon: dose.isTaken
              ? CupertinoIcons.checkmark_alt
              : dose.isSkipped
              ? CupertinoIcons.xmark
              : CupertinoIcons.capsule_fill,
          accent: dose.isTaken
              ? DocMeAccent.primary
              : dose.isSkipped
              ? DocMeAccent.neutral
              : DocMeAccent.medication,
          title: name,
          subtitle: title == null
              ? '${state[0].toUpperCase()}${state.substring(1)}'
              : '$time, $state',
          trailing: dose.isPending
              ? null
              : DocMeButton.quiet(
                  context,
                  label: 'Undo',
                  onTap: () => saved(context, medicines.clear(dose)),
                ),
        ),
        if (dose.isPending)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              spacing: 10,
              children: [
                Expanded(
                  flex: 3,
                  child: DocMeButton(
                    label: 'Taken',
                    icon: CupertinoIcons.checkmark_alt,
                    onTap: () => log(skipped: false),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: DocMeButton.quiet(
                    context,
                    label: 'Skip',
                    onTap: () => log(skipped: true),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
