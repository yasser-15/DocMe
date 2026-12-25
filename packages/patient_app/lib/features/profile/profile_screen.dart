import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../app/result_builder.dart';
import '../../data/backend.dart';
import '../../data/health_controller.dart';
import '../health/health_section.dart';
import '../records/health_platform.dart';
import '../records/identity_page.dart';
import '../records/medical_file_page.dart';
import '../settings/settings_page.dart';

/// Identity, medical file, coverage, connected sources, and data controls.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.account, required this.health});

  final Account account;
  final HealthController health;

  @override
  Widget build(BuildContext context) {
    void Function() notYet(String title, String message) =>
        () => showNotAvailable(context, title: title, message: message);

    return DocMePage(
      children: [
        _IdentityCard(account: account),

        const SectionHeader('Medical file'),
        ListenableBuilder(
          listenable: account.record,
          builder: (context, _) => _medicalFile(context),
        ),

        const SectionHeader('App'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.gear_solid,
              accent: DocMeAccent.neutral,
              title: 'Settings',
              subtitle: 'Notifications, calendar, appearance and home address',
              onTap: () => Navigator.of(context).push(
                CupertinoPageRoute<void>(
                  builder: (_) => SettingsPage(
                    alerts: account.alerts,
                    calendar: account.calendar,
                  ),
                ),
              ),
            ),
          ],
        ),

        const SectionHeader('Insurance'),
        ContentGroup(
          children: [
            ContentTile(
              icon: CupertinoIcons.shield_fill,
              accent: DocMeAccent.primary,
              title: 'Insurance plan',
              subtitle: 'Not added',
              onTap: notYet(
                'Plans can’t be added yet',
                'Ask your insurer which providers they cover.',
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

        if (healthPlatformName != null) ...[
          const SectionHeader('Connected sources'),
          HealthLinkCard(health),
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
              title: 'Language',
              subtitle: 'English',
              onTap: notYet(
                'Language can’t be changed yet',
                'DocMe is only available in English for now.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
        DocMeButton.quiet(context, label: 'Sign out', onTap: account.signOut),
      ],
    );
  }

  Widget _medicalFile(BuildContext context) {
    final record = account.record;
    if (!record.isLoaded) {
      final failure = record.failure;
      return ContentCard(
        child: failure == null
            ? const CupertinoActivityIndicator()
            : LoadFailure(failure: failure, onRetry: account.refresh),
      );
    }
    final file = record.file;
    return ContentGroup(
      children: [
        if (file == null)
          ContentTile(
            icon: CupertinoIcons.creditcard_fill,
            accent: DocMeAccent.primary,
            title: 'Create your medical file',
            subtitle: 'Take a photo of your identity card, or type it in',
            onTap: () => editIdentity(context, record, account.photos),
          )
        else
          ContentTile(
            icon: CupertinoIcons.folder_fill,
            accent: DocMeAccent.primary,
            title: file.fullName,
            subtitle: 'Number ${file.idNumber}, ${ageLabel(file, record.now)}',
            onTap: () => Navigator.of(context).push(
              CupertinoPageRoute<void>(
                builder: (_) => MedicalFilePage(account: account),
              ),
            ),
          ),
      ],
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({required this.account});

  final Account account;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: account.profile,
    builder: (context, profile, _) => _card(context, profile),
  );

  /// Shows the email alone until [profile] has loaded.
  Widget _card(BuildContext context, Profile? profile) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      child: Row(
        spacing: 16,
        children: [
          InitialsAvatar(
            initials: Provider.initialsOf(profile?.fullName ?? account.email),
            accent: DocMeAccent.primary,
            size: 60,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  profile?.fullName ?? account.email,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.6,
                    color: tokens.ink,
                  ),
                ),
                if (profile != null)
                  Text(
                    '${account.email}\n'
                    'Member since ${formatMonth(profile.createdAt)}',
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
