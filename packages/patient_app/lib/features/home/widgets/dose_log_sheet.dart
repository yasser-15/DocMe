import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../app/not_loaded.dart';
import '../../../data/medicine_controller.dart';
import '../../medicines/dose_tile.dart';

/// Every dose for today, each of which can be logged or corrected.
Future<void> showDoseLog(BuildContext context, MedicineController medicines) {
  return showDocMeSheet(
    context,
    title: 'Today’s doses',
    builder: (context) => ListenableBuilder(
      listenable: medicines,
      builder: (context, _) => !medicines.isLoaded
          ? NotLoaded(failure: medicines.failure, onRetry: medicines.load)
          : medicines.today.isEmpty
          ? const EmptyState(
              icon: CupertinoIcons.capsule,
              title: 'No doses today',
              message: 'The medicines you add show up here when they are due.',
            )
          : ContentGroup(
              children: [
                for (final dose in medicines.today)
                  DoseTile(
                    dose: dose,
                    medicines: medicines,
                    title: dose.medicine.label,
                  ),
              ],
            ),
    ),
  );
}
