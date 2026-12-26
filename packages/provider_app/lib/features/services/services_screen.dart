import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';
import '../profile/timezone_picker.dart';
import 'service_page.dart';

/// What patients can book, for how much and when.
class ServicesScreen extends StatefulWidget {
  const ServicesScreen({super.key, required this.office});

  final Office office;

  @override
  State<ServicesScreen> createState() => _ServicesScreenState();
}

class _ServicesScreenState extends State<ServicesScreen> with ReloadWhenShown {
  Future<void> _open(OwnService? service, List<OwnService> all) async {
    final changed = await Navigator.of(context).push(
      CupertinoPageRoute<bool>(
        builder: (_) => ServicePage(
          office: widget.office,
          service: service,
          lastCurrency: all.lastOrNull?.offering.currency,
        ),
      ),
    );
    if (changed == true && mounted) reload();
  }

  @override
  Widget build(BuildContext context) => DocMePage(
    maxWidth: DocMeLayout.maxContentWidth,
    children: [
      ResultBuilder(
        query: reloads,
        load: () => widget.office.provider.services(widget.office.session),
        builder: (context, services) => services.isEmpty
            ? EmptyState(
                icon: CupertinoIcons.square_list,
                title: 'No services yet',
                message:
                    'Add what patients can book with you, with its price and '
                    'opening times.',
                action: DocMeButton(
                  label: 'Add a service',
                  onTap: () => _open(null, services),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  _Timezone(office: widget.office),
                  AdaptiveGrid(
                    minItemWidth: 300,
                    children: [
                      for (final service in services)
                        _ServiceCard(
                          service: service,
                          onTap: () => _open(service, services),
                        ),
                    ],
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: DocMeButton(
                      label: 'Add a service',
                      icon: CupertinoIcons.add,
                      onTap: () => _open(null, services),
                    ),
                  ),
                ],
              ),
      ),
    ],
  );
}

class _Timezone extends StatelessWidget {
  const _Timezone({required this.office});

  final Office office;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: office.account,
    builder: (context, account, _) => switch (account?.profile) {
      null => const SizedBox.shrink(),
      final profile => MutedText(
        'Opening times are in the time zone '
        '${timezoneLabel(profile.timezone)}.',
      ),
    },
  );
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.service, required this.onTap});

  final OwnService service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final OwnService(:offering, :isPublished, :openingTimes) = service;
    final days = {for (final time in openingTimes) time.weekday};
    return ContentCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(
            offering.name,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          ),
          Text(
            '${formatPrice(offering.price, offering.currency)} · '
            '${offering.durationMin} min · ${offering.visitMode.label}',
            style: TextStyle(fontSize: 15, color: tokens.ink),
          ),
          MutedText(
            days.isEmpty
                ? 'No opening times, so nobody can book it'
                : formatWeekdays(days),
          ),
          StatusBadge(
            isPublished ? 'Visible to patients' : 'Hidden',
            accent: isPublished ? DocMeAccent.primary : DocMeAccent.neutral,
          ),
        ],
      ),
    );
  }
}
