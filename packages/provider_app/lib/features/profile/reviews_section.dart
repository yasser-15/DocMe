import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';

/// What patients wrote on DocMe, and apart from it what is on Google: its rules
/// forbid mixing the two.
class ReviewsSection extends StatelessWidget {
  const ReviewsSection({
    super.key,
    required this.office,
    required this.provider,
    required this.reloads,
  });

  final Office office;
  final Provider provider;
  final int reloads;

  @override
  Widget build(BuildContext context) => ResultBuilder(
    query: reloads,
    load: () => office.provider.reviews(office.session),
    builder: (context, reviews) {
      final google = [...reviews.where((review) => review.isFromGoogle)];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 24,
        children: [
          _Reviews(
            place: 'DocMe',
            average: provider.averageRating,
            count: provider.reviewCount,
            reviews: [...reviews.where((review) => !review.isFromGoogle)],
            note: 'Patients can review a visit once it is completed.',
          ),
          if (provider.googleReviewCount > 0 || google.isNotEmpty)
            _Reviews(
              place: 'Google',
              average: provider.googleRating,
              count: provider.googleReviewCount,
              reviews: google,
              note:
                  'The newest reviews of your clinic on Google. Patients see '
                  'them in DocMe only once Google has agreed to it.',
            ),
        ],
      );
    },
  );
}

class _Reviews extends StatefulWidget {
  const _Reviews({
    required this.place,
    required this.average,
    required this.count,
    required this.reviews,
    required this.note,
  });

  final String place;
  final double? average;
  final int count;
  final List<Rating> reviews;
  final String note;

  @override
  State<_Reviews> createState() => _ReviewsState();
}

class _ReviewsState extends State<_Reviews> {
  static const _few = 5;

  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final _Reviews(:place, :average, :count, :reviews) = widget;
    final hidden = _all ? 0 : reviews.length - _few;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                average == null
                    ? 'No reviews on $place yet'
                    : '${average.toStringAsFixed(1)} on $place, from $count '
                          '${count == 1 ? 'review' : 'reviews'}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: DocMeTokens.of(context).ink,
                ),
              ),
              MutedText(widget.note),
            ],
          ),
        ),
        for (final review in _all ? reviews : reviews.take(_few))
          _ReviewCard(review),
        if (hidden > 0)
          DocMeButton.quiet(
            context,
            label: 'Show $hidden more from $place',
            onTap: () => setState(() => _all = true),
          ),
      ],
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard(this.review);

  final Rating review;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final when = formatMonth(review.createdAt);
    // One stop per review for screen readers.
    return Semantics(
      container: true,
      child: ContentCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Semantics(
              label: '${review.stars} out of 5 stars',
              child: Row(
                spacing: 2,
                children: [
                  for (var i = 1; i <= 5; i++)
                    Icon(
                      i <= review.stars
                          ? CupertinoIcons.star_fill
                          : CupertinoIcons.star,
                      size: 15,
                      color: tokens.accent(DocMeAccent.medication),
                    ),
                ],
              ),
            ),
            if (review.review case final text? when text.isNotEmpty)
              Text(
                text,
                style: TextStyle(fontSize: 15, height: 1.4, color: tokens.ink),
              ),
            MutedText(
              review.isFromGoogle
                  ? '${review.authorName.isEmpty ? 'Google user' : review.authorName}, '
                        '$when, from Google'
                  : 'Patient, $when',
            ),
          ],
        ),
      ),
    );
  }
}
