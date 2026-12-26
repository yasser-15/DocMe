import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../connections/parts.dart';

/// What is still missing before patients can find the doctor.
class FoundCard extends StatelessWidget {
  const FoundCard({
    super.key,
    required this.account,
    required this.hasService,
    required this.onServices,
    required this.onProfile,
  });

  final ProviderAccount account;
  final bool hasService;
  final VoidCallback onServices;
  final VoidCallback onProfile;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final count = account.googleReviews;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Get found by patients'),
        ContentGroup(
          children: [
            _step(
              tokens,
              icon: CupertinoIcons.square_list_fill,
              title: 'Add a service',
              subtitle: 'What patients can book, and when.',
              done: hasService,
              onTap: onServices,
            ),
            _step(
              tokens,
              icon: CupertinoIcons.star_fill,
              title: 'Connect Google Business',
              subtitle:
                  'You need more than ${account.reviewsNeeded - 1} reviews '
                  'there. ${switch (count) {
                    0 => 'None counted so far.',
                    1 => '1 review so far.',
                    _ => '$count reviews so far.',
                  }}',
              done: account.isListed,
              onTap: onProfile,
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: MutedText('Patients see you once both are done.'),
        ),
      ],
    );
  }

  Widget _step(
    DocMeTokens tokens, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool done,
    required VoidCallback onTap,
  }) => ContentTile(
    icon: icon,
    accent: DocMeAccent.primary,
    title: title,
    subtitle: done ? 'Done' : subtitle,
    trailing: done
        ? Icon(
            CupertinoIcons.checkmark_circle_fill,
            size: 22,
            color: tokens.accent(DocMeAccent.primary),
          )
        : null,
    onTap: onTap,
  );
}
