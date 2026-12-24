import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

/// Share of doses taken on each day, with the weekday below it.
class WeekBars extends StatelessWidget {
  const WeekBars({
    super.key,
    required this.days,
    required this.shareOf,
    required this.semanticLabel,
    this.height = 40,
  });

  final List<DateTime> days;

  /// From 0 to 1, or null for a day without doses, which gets no bar.
  final double? Function(DateTime day) shareOf;
  final String semanticLabel;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    const radius = BorderRadius.all(Radius.circular(4));
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Row(
        spacing: 4,
        children: [
          for (final day in days)
            Expanded(
              child: Column(
                spacing: 4,
                children: [
                  Container(
                    height: height,
                    alignment: Alignment.bottomCenter,
                    decoration: shareOf(day) == null
                        ? null
                        : BoxDecoration(
                            color: tokens.surfaceMuted,
                            borderRadius: radius,
                          ),
                    child: FractionallySizedBox(
                      heightFactor: shareOf(day) ?? 0,
                      widthFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.accent(DocMeAccent.primary),
                          borderRadius: radius,
                        ),
                      ),
                    ),
                  ),
                  // A chart label in a very narrow column: fixed size, and the
                  // chart is described to screen readers as a whole.
                  Text(
                    DateFormat.E().format(day)[0],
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
}
