import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../data/days.dart';
import '../../data/health_controller.dart';
import '../../data/health_source.dart';
import 'day_chart.dart';
import 'metric_info.dart';

/// One metric over a week or a month, with every day as text below it.
class MetricPage extends StatefulWidget {
  const MetricPage({super.key, required this.metric, required this.health});

  final HealthMetric metric;
  final HealthController health;

  @override
  State<MetricPage> createState() => _MetricPageState();
}

class _MetricPageState extends State<MetricPage> {
  static const _periods = {
    '7 days': 7,
    '30 days': HealthController.historyDays,
  };

  String _period = _periods.keys.first;

  /// Null shows the latest reading.
  DateTime? _picked;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.health,
    builder: (context, _) =>
        DetailPage(title: widget.metric.label, children: _content(context)),
  );

  List<Widget> _content(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final metric = widget.metric;
    final now = widget.health.now;
    final days = lastDays(now, _periods[_period]!);
    final readings = [
      for (final r in widget.health.of(metric))
        if (!r.day.isBefore(days.first)) r,
    ];
    final shown =
        readings.where((r) => r.day == _picked).firstOrNull ??
        readings.lastOrNull;

    return [
      ChoiceChips(
        options: _periods.keys.toList(),
        selected: _period,
        onSelected: (period) => setState(() {
          _period = period;
          _picked = null;
        }),
      ),
      const SizedBox(height: 14),
      ContentCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (shown == null)
              EmptyState(
                icon: metric.icon,
                title: 'No readings',
                message: 'Nothing was recorded in the last $_period.',
              )
            else ...[
              Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      formatRecentDay(shown.day, now),
                      style: TextStyle(fontSize: 14, color: tokens.inkMuted),
                    ),
                    Text(
                      metric.describe(shown),
                      style: TextStyle(
                        fontSize: 28,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -1,
                        color: tokens.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              DayChart.detailed(
                days: days,
                readings: readings,
                color: tokens.accent(metric.accent),
                semanticLabel:
                    '${metric.label} over the last $_period. '
                    '${metric.summarise(readings)}. Every day is listed below.',
                axisLabel: metric.axisLabel,
                selected: shown.day,
                onSelected: (day) => setState(() => _picked = day),
              ),
              const SizedBox(height: 14),
              Text(
                metric.summarise(readings),
                style: TextStyle(fontSize: 14, color: tokens.inkMuted),
              ),
            ],
          ],
        ),
      ),
      if (readings.isNotEmpty) ...[
        SectionHeader('Last $_period'),
        ContentCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final reading in readings.reversed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  // Two lines when the text is too large for one.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    children: [
                      Text(
                        formatRecentDay(reading.day, now),
                        style: TextStyle(fontSize: 15, color: tokens.inkMuted),
                      ),
                      Text(
                        metric.describe(reading),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }
}
