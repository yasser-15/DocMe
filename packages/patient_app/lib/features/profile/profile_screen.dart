import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/not_available.dart';
import '../../data/sample_data.dart';
import '../records/health_platform.dart';
import '../records/records_screen.dart';

/// Identity, coverage, connected sources, and data controls.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final platform = healthPlatformName;

    void Function() notYet(String title, String message) =>
        () => showNotAvailable(context, title: title, message: message);

    return DocMePage(
      children: [
        const _IdentityCard(),

        const SectionHeader('Insurance'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.shield_fill,
              accent: DocMeAccent.primary,
              title: 'HealthGuard Basic',
              subtitle: 'Covers 4 specialists',
              onTap: notYet(
                'Plans can’t be managed yet',
                'Contact HealthGuard to change your cover.',
              ),
            ),
            ContentTile(
              icon: CupertinoIcons.checkmark_shield_fill,
              accent: DocMeAccent.info,
              title: 'Check provider coverage',
              subtitle: 'Is this doctor covered by my plan?',
              onTap: notYet(
                'Coverage check isn’t available yet',
                'Ask the clinic or your insurer before booking.',
              ),
            ),
          ],
        ),

        if (platform != null) ...[
          const SectionHeader('Connected sources'),
          ContentGroup(
            children: [
              ContentTile(
                icon: CupertinoIcons.heart_fill,
                accent: DocMeAccent.emergency,
                title: platform,
                subtitle: 'Not connected',
                onTap: () => showSyncNotAvailable(context, platform),
              ),
            ],
          ),
        ],

        const SectionHeader('Your data'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.arrow_down_doc_fill,
              accent: DocMeAccent.neutral,
              title: 'Export health records',
              subtitle: 'JSON or PDF',
              onTap: notYet(
                'Export isn’t available yet',
                'You’ll be able to download your records here.',
              ),
            ),
            ContentTile(
              icon: CupertinoIcons.hand_raised_fill,
              accent: DocMeAccent.medication,
              title: 'Sharing and consent',
              subtitle: 'Control what clinicians can see',
              onTap: notYet(
                'Sharing controls aren’t available yet',
                'You’ll choose what each clinician can see here.',
              ),
            ),
            ContentTile(
              icon: CupertinoIcons.globe,
              accent: DocMeAccent.info,
              title: 'Region and language',
              subtitle: 'Kampala, Uganda. English',
              onTap: notYet(
                'Region can’t be changed yet',
                'DocMe is only available in English for now.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        DocMeButton.quiet(
          context,
          label: 'Sign out',
          onTap: notYet(
            'You’re not signed in',
            'Accounts aren’t available yet, so there’s nothing to sign out of.',
          ),
        ),
      ],
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard();

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      child: Row(
        spacing: 16,
        children: [
          InitialsAvatar(
            initials: Provider.initialsOf(SampleData.patientName),
            accent: DocMeAccent.primary,
            size: 60,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  SampleData.patientName,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.6,
                    color: tokens.ink,
                  ),
                ),
                Text(
                  'Patient since March 2025',
                  style: TextStyle(fontSize: 14, color: tokens.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
