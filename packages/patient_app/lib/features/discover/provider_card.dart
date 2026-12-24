import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../app/not_available.dart';

DocMeAccent _accentFor(Provider provider) => switch (provider.specialty) {
  'Cardiology' => DocMeAccent.emergency,
  'Dermatology' => DocMeAccent.medication,
  'Neurology' => DocMeAccent.neutral,
  _ => DocMeAccent.info,
};

/// One provider in the Discover results.
class ProviderCard extends StatelessWidget {
  const ProviderCard({super.key, required this.provider});

  final Provider provider;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      onTap: () => _showProvider(context, provider),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Row(
            spacing: 14,
            children: [
              InitialsAvatar(
                initials: provider.initials,
                accent: _accentFor(provider),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      provider.fullName,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                        color: tokens.ink,
                      ),
                    ),
                    Text(
                      '${provider.specialty} · ${provider.clinic}',
                      style: TextStyle(fontSize: 14, color: tokens.inkMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _Facts(provider: provider),
        ],
      ),
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts({required this.provider});

  final Provider provider;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);

    Widget fact(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(icon, size: 14, color: tokens.inkMuted),
        Flexible(
          child: Text(
            text,
            style: TextStyle(fontSize: 14, color: tokens.ink),
          ),
        ),
      ],
    );

    final rating = provider.averageRating;
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      children: [
        fact(
          CupertinoIcons.star_fill,
          rating == null ? 'New' : '$rating (${provider.reviewCount})',
        ),
        if (provider.distanceKm case final km?)
          fact(CupertinoIcons.location_solid, '$km km'),
        if (provider.fromPrice case final price?)
          fact(
            CupertinoIcons.tag_fill,
            'From ${NumberFormat.simpleCurrency(name: provider.currency, decimalDigits: 0).format(price)}',
          ),
      ],
    );
  }
}

Future<void> _showProvider(BuildContext context, Provider provider) {
  return showDocMeSheet(
    context,
    title: provider.fullName,
    builder: (sheetContext) {
      final tokens = DocMeTokens.of(sheetContext);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          ContentCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Text(
                  '${provider.specialty} · ${provider.clinic}',
                  style: TextStyle(fontSize: 16, color: tokens.ink),
                ),
                _Facts(provider: provider),
              ],
            ),
          ),
          DocMeButton(
            label: 'Book a visit',
            onTap: () => showNotAvailable(
              sheetContext,
              title: 'Booking isn’t available yet',
              message:
                  'For now, contact ${provider.clinic} directly to arrange '
                  'a visit.',
            ),
          ),
        ],
      );
    },
  );
}
