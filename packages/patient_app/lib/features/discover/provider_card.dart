import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../appointments/visit_mode_icon.dart';
import '../provider/provider_facts.dart';
import '../provider/provider_page.dart';
import '../provider/provider_photo.dart';

/// One provider in the Discover results.
class ProviderCard extends StatelessWidget {
  const ProviderCard({super.key, required this.listing, required this.account});

  final ProviderListing listing;
  final Account account;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final provider = listing.provider;
    return ContentCard(
      onTap: () => Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => ProviderPage(listing: listing, account: account),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Row(
            spacing: 14,
            children: [
              ProviderAvatar(provider: provider, account: account),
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
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              ...ratingFacts(provider),
              ?distanceFact(context, provider, account.location.value),
              if (provider.address case final address? when address.isNotEmpty)
                Fact(CupertinoIcons.map_pin_ellipse, address),
              if (provider.fromPrice case final price?)
                Fact(
                  CupertinoIcons.tag_fill,
                  'From ${formatPrice(price, provider.currency!)}',
                ),
              for (final mode in {
                for (final service in listing.services) service.visitMode,
              })
                Fact(mode.icon, mode.label),
            ],
          ),
        ],
      ),
    );
  }
}
