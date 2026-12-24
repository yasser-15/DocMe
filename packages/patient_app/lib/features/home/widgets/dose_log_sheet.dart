import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../app/formats.dart';
import '../../../data/dose_controller.dart';

/// Every dose for today, each of which can be logged or corrected.
Future<void> showDoseLog(BuildContext context, DoseController doses) {
  return showDocMeSheet(
    context,
    title: 'Today’s doses',
    builder: (context) => ListenableBuilder(
      listenable: doses,
      builder: (context, _) => ContentGroup(
        children: [
          for (final dose in doses.doses)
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
              title: dose.medicationLabel,
              subtitle: [
                formatTime(context, dose.dueAt),
                if (dose.isTaken) 'taken',
                if (dose.isSkipped) 'skipped',
              ].join(', '),
              trailing: dose.isPending
                  ? DocMeButton(
                      label: 'Taken',
                      onTap: () => doses.log(dose, skipped: false),
                    )
                  : DocMeButton.quiet(
                      context,
                      label: 'Undo',
                      onTap: () => doses.clear(dose),
                    ),
            ),
        ],
      ),
    ),
  );
}
