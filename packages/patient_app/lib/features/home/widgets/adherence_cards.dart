import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../../data/days.dart';
import '../../../data/medicine_controller.dart';
import '../../medicines/week_bars.dart';
import 'adherence_ring.dart';

/// Adherence over the last month next to the current streak.
class AdherenceCards extends StatelessWidget {
  const AdherenceCards({super.key, required this.medicines});

  final MedicineController medicines;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final (:taken, :due) = medicines.adherence();
    final streak = medicines.streak;

    return AdaptiveGrid(
      minItemWidth: 140,
      children: [
        ContentCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              AdherenceRing(value: taken / due),
              Text(
                '$taken of $due doses taken in '
                '${MedicineController.historyDays} days',
                style: TextStyle(fontSize: 14, color: tokens.inkMuted),
              ),
            ],
          ),
        ),
        ContentCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 14,
            children: [
              MetricTile(
                value: '$streak',
                label: streak == 1 ? 'day in a row' : 'days in a row',
              ),
              WeekBars(
                days: lastDays(medicines.now, 7),
                shareOf: medicines.shareTaken,
                semanticLabel: 'Doses taken over the last 7 days',
              ),
            ],
          ),
        ),
      ],
    );
  }
}
