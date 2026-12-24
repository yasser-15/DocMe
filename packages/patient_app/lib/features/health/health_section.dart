import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../data/days.dart';
import '../../data/health_controller.dart';
import '../../data/health_source.dart';
import '../records/health_platform.dart';
import 'day_chart.dart';
import 'metric_info.dart';
import 'metric_page.dart';

/// The readings from the phone's health app, or the way to connect it.
class HealthSection extends StatelessWidget {
  const HealthSection({super.key, required this.health});

  final HealthController health;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: health,
    builder: (context, _) {
      if (!health.isSupported) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeader('Health'),
          if (health.isConnected) _readings() else HealthLinkCard(health),
        ],
      );
    },
  );

  Widget _readings() {
    if (!health.isLoaded) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: CupertinoActivityIndicator(),
      );
    }
    final metrics = [
      for (final metric in HealthMetric.values)
        if (health.of(metric).isNotEmpty) metric,
    ];
    if (metrics.isEmpty) {
      return ContentCard(
        child: EmptyState(
          icon: CupertinoIcons.heart,
          title: 'No readings yet',
          message:
              'Nothing was found in $healthPlatformName for the last 30 days, '
              'or DocMe may not read it.',
        ),
      );
    }
    return AdaptiveGrid(
      minItemWidth: 150,
      children: [
        for (final metric in metrics)
          _MetricCard(metric: metric, health: health),
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({required this.metric, required this.health});

  final HealthMetric metric;
  final HealthController health;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final now = health.now;
    final latest = health.of(metric).last;
    final color = tokens.accent(metric.accent);
    return ContentCard(
      padding: const EdgeInsets.all(16),
      onTap: () => Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => MetricPage(metric: metric, health: health),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        spacing: 12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                spacing: 6,
                children: [
                  Icon(metric.icon, size: 15, color: color),
                  Expanded(
                    child: Text(
                      metric.label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: tokens.ink,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                metric.format(latest),
                style: TextStyle(
                  fontSize: 23,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.8,
                  color: tokens.ink,
                ),
              ),
              Text(
                [
                  if (metric.unit.isNotEmpty) metric.unit,
                  formatRecentDay(latest.day, now),
                ].join(', '),
                style: TextStyle(fontSize: 13, color: tokens.inkMuted),
              ),
            ],
          ),
          DayChart.compact(
            days: lastDays(now, 7),
            readings: health.of(metric),
            color: color,
            semanticLabel: '${metric.label} over the last 7 days',
          ),
        ],
      ),
    );
  }
}

/// Says whether the health app is connected, and connects or disconnects it.
class HealthLinkCard extends StatefulWidget {
  const HealthLinkCard(this.health, {super.key});

  final HealthController health;

  @override
  State<HealthLinkCard> createState() => _HealthLinkCardState();
}

class _HealthLinkCardState extends State<HealthLinkCard> {
  bool _busy = false;

  Future<void> _connect() async {
    setState(() => _busy = true);
    await connectHealth(context, widget.health);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.health,
    builder: (context, _) => _card(context),
  );

  Widget _card(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final health = widget.health;
    final platform = healthPlatformName;
    return ContentCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 14,
        children: [
          const AccentIcon(
            icon: CupertinoIcons.heart_fill,
            accent: DocMeAccent.emergency,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  health.isConnected
                      ? '$platform is connected'
                      : platform == null
                      ? 'Health readings'
                      : 'Connect $platform',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                Text(
                  platform == null
                      ? 'Open DocMe on your phone to see readings from Apple '
                            'Health or Health Connect.'
                      : health.isConnected
                      ? 'Your readings are on Today. They stay on this phone.'
                      : 'See your steps, sleep, heart rate and more as charts. '
                            'DocMe only reads them, and they stay on this '
                            'phone.',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: tokens.inkMuted,
                  ),
                ),
                if (platform != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 11),
                    child: health.isConnected
                        ? DocMeButton.quiet(
                            context,
                            label: 'Disconnect',
                            onTap: health.disconnect,
                          )
                        : DocMeButton(
                            label: health.needsInstall
                                ? 'Get $platform'
                                : 'Connect',
                            icon: CupertinoIcons.link,
                            onTap: _busy ? null : _connect,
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

/// Asks for permission, and says so when none was given.
Future<void> connectHealth(
  BuildContext context,
  HealthController health,
) async {
  final platform = healthPlatformName!;
  // The store opens instead of a permission screen, so there is no answer yet.
  final installing = health.needsInstall;
  final allowed = await health.connect();
  if (allowed || installing || !context.mounted) return;
  await showNotAvailable(
    context,
    title: '$platform isn’t connected',
    message:
        'Nothing was allowed. If no question appeared, open $platform and '
        'allow DocMe under app permissions.',
  );
}
