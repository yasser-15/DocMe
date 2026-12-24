import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../../data/dose_controller.dart';
import '../../../data/sample_data.dart';
import 'adherence_ring.dart';

/// Adherence over the last month next to the current streak.
class AdherenceCards extends StatelessWidget {
  const AdherenceCards({super.key, required this.doses});

  final DoseController doses;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final adherence = doses.adherence;
    final streak = adherence.currentStreakDays;

    return AdaptiveGrid(
      minItemWidth: 140,
      children: [
        ContentCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              AdherenceRing(value: adherence.ratio),
              Text(
                '${adherence.taken} doses taken in 30 days',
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
              _WeekBars(
                now: doses.now,
                shares: [
                  ...SampleData.lastSixDays,
                  doses.takenToday / doses.doses.length,
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Share of doses taken on each of the last seven days, ending today.
class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.now, required this.shares});

  final DateTime now;
  final List<double> shares;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Semantics(
      label: 'Doses taken over the last 7 days',
      excludeSemantics: true,
      child: Row(
        spacing: 5,
        children: [
          for (final (i, share) in shares.indexed)
            Expanded(
              child: Column(
                spacing: 5,
                children: [
                  Container(
                    height: 40,
                    alignment: Alignment.bottomCenter,
                    decoration: BoxDecoration(
                      color: tokens.surfaceMuted,
                      borderRadius: const BorderRadius.all(Radius.circular(5)),
                    ),
                    child: FractionallySizedBox(
                      heightFactor: share.clamp(0.0, 1.0),
                      widthFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.accent(DocMeAccent.primary),
                          borderRadius: const BorderRadius.all(
                            Radius.circular(5),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // A chart label in a very narrow column: fixed size, and the
                  // row above is described to screen readers as a whole.
                  Text(
                    _weekday(shares.length - 1 - i),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 11, color: tokens.inkMuted),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _weekday(int daysAgo) =>
      DateFormat.E().format(DateTime(now.year, now.month, now.day - daysAgo))[0];
}
