import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/app_settings.dart';
import '../../data/location.dart';
import '../../app/distance.dart';

DocMeAccent accentFor(Provider provider) => switch (provider.specialty) {
  'Cardiology' => DocMeAccent.emergency,
  'Dermatology' => DocMeAccent.medication,
  'Neurology' => DocMeAccent.neutral,
  _ => DocMeAccent.info,
};

/// A small icon followed by a few words.
class Fact extends StatelessWidget {
  const Fact(this.icon, this.text, {super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 5,
      children: [
        Icon(icon, size: 14, color: tokens.inkMuted),
        Flexible(
          child: Text(text, style: TextStyle(fontSize: 14, color: tokens.ink)),
        ),
      ],
    );
  }
}

/// The ratings on DocMe and on Google. Google does not allow one figure for both.
List<Fact> ratingFacts(Provider provider) => [
  if (provider.averageRating case final average?)
    Fact(
      CupertinoIcons.star_fill,
      '${average.toStringAsFixed(1)} (${provider.reviewCount})',
    )
  else if (provider.googleRating == null)
    const Fact(CupertinoIcons.star_fill, 'New'),
  if (provider.googleRating case final rating?)
    Fact(
      CupertinoIcons.star,
      '${rating.toStringAsFixed(1)} on Google (${provider.googleReviewCount})',
    ),
];

/// Distance in the user's unit, or null when either end is unknown.
Fact? distanceFact(BuildContext context, Provider provider, LatLng? from) {
  final Provider(:latitude, :longitude) = provider;
  if (from == null || latitude == null || longitude == null) return null;
  final km = distanceKm(from, (latitude: latitude, longitude: longitude));
  final unit = SettingsScope.of(context).distanceUnit;
  return Fact(CupertinoIcons.location_solid, formatDistance(km, unit));
}
