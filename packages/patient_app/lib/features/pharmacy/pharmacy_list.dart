import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../app/links.dart';
import '../../data/app_settings.dart';
import '../../data/backend.dart';
import '../../data/location.dart';
import '../../app/location_problem.dart';
import '../../app/distance.dart';

/// Pharmacies, closest first once the user shares where they are. Distances are
/// worked out on the phone.
class PharmacyList extends StatefulWidget {
  const PharmacyList({
    super.key,
    required this.account,
    required this.pharmacies,
    required this.selected,
    required this.onSelected,
    this.belowSelected,
  });

  final Account account;
  final List<Pharmacy> pharmacies;
  final Pharmacy? selected;
  final ValueChanged<Pharmacy> onSelected;

  /// Shown right under the selected pharmacy.
  final Widget? belowSelected;

  @override
  State<PharmacyList> createState() => _PharmacyListState();
}

class _PharmacyListState extends State<PharmacyList> {
  static const _step = 10;

  /// Farther than this is not "near you".
  static const _nearKm = 50;

  int _shown = _step;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    widget.account.findLocation(ask: false);
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    final found = await widget.account.findLocation(ask: true);
    if (!mounted) return;
    setState(() => _locating = false);
    if (!found) await showLocationProblem(context);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.account.location,
    builder: (context, location, _) => _list(context, location),
  );

  Widget _list(BuildContext context, LatLng? location) {
    final tokens = DocMeTokens.of(context);
    final found = [
      for (final pharmacy in widget.pharmacies)
        (
          pharmacy: pharmacy,
          km: location == null
              ? null
              : distanceKm(location, (
                  latitude: pharmacy.latitude,
                  longitude: pharmacy.longitude,
                )),
        ),
    ];
    if (found.isEmpty) {
      return const EmptyState(
        icon: CupertinoIcons.bandage_fill,
        title: 'No pharmacies yet',
        message: 'None have been added to DocMe.',
      );
    }
    if (location != null) found.sort((a, b) => a.km!.compareTo(b.km!));
    final closest = found.first.km;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (location == null)
          DocMeButton(
            icon: CupertinoIcons.location_solid,
            label: _locating ? 'Finding you…' : 'Show the closest first',
            onTap: _locating ? null : _locate,
          ),
        if (closest != null && closest > _nearKm)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(
              'DocMe has no pharmacies near you yet. These are the closest.',
              style: TextStyle(fontSize: 14, color: tokens.inkMuted),
            ),
          ),
        for (final (:pharmacy, :km) in found.take(_shown)) ...[
          _PharmacyCard(
            pharmacy: pharmacy,
            km: km,
            selected: pharmacy.id == widget.selected?.id,
            onSelected: pharmacy.acceptsOrders
                ? () => widget.onSelected(pharmacy)
                : null,
          ),
          if (pharmacy.id == widget.selected?.id) ?widget.belowSelected,
        ],
        if (found.length > _shown)
          DocMeButton.quiet(
            context,
            label: 'Show more',
            onTap: () => setState(() => _shown += _step),
          ),
        // Its licence asks for this wherever imported pharmacies are shown.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Some listings © OpenStreetMap contributors',
            style: TextStyle(fontSize: 13, color: tokens.inkMuted),
          ),
        ),
      ],
    );
  }
}

class _PharmacyCard extends StatelessWidget {
  const _PharmacyCard({
    required this.pharmacy,
    required this.km,
    required this.selected,
    required this.onSelected,
  });

  final Pharmacy pharmacy;

  /// Null when it is not known where the user is.
  final double? km;
  final bool selected;

  /// Null when it has to be called instead.
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final muted = TextStyle(fontSize: 14, color: tokens.inkMuted);
    final unit = SettingsScope.of(context).distanceUnit;
    final details = Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(
                  pharmacy.name,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
                if (pharmacy.place.isNotEmpty)
                  Text(pharmacy.place, style: muted),
                Text(
                  [
                    if (km != null) formatDistance(km!, unit),
                    if (!pharmacy.acceptsOrders)
                      pharmacy.phone.isEmpty
                          ? 'Visit to order'
                          : 'Call or visit to order'
                    else if (pharmacy.delivers)
                      'Collect or delivery'
                    else
                      'Collect',
                  ].join(' · '),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
              ],
            ),
          ),
          if (onSelected != null)
            Icon(
              selected
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              size: 22,
              color: selected ? tokens.ink : tokens.inkMuted,
            ),
        ],
      ),
    );
    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: ContentCard.radius,
        border: Border.all(
          color: selected ? tokens.action : tokens.hairline,
          width: 2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onSelected == null)
            details
          else
            Pressable(
              onTap: onSelected,
              selected: selected,
              borderRadius: ContentCard.radius,
              child: details,
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Wrap(
              children: [
                if (pharmacy.phone.isNotEmpty)
                  _Link(
                    icon: CupertinoIcons.phone_fill,
                    label: 'Call',
                    semanticLabel: 'Call ${pharmacy.name}',
                    onTap: () => openLink(context, callLink(pharmacy)),
                  ),
                _Link(
                  icon: CupertinoIcons.map_fill,
                  label: 'Directions',
                  semanticLabel: 'Directions to ${pharmacy.name}',
                  onTap: () => openLink(
                    context,
                    mapLink(pharmacy, defaultTargetPlatform),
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

class _Link extends StatelessWidget {
  const _Link({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = DocMeTokens.of(context).accent(DocMeAccent.primary);
    return Pressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Icon(icon, size: 16, color: color),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
