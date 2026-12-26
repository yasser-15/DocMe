import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/browser.dart';
import '../connections/parts.dart';
import 'edit_profile_page.dart';
import 'google_business_card.dart';
import 'photos_section.dart';
import 'reviews_section.dart';
import 'timezone_picker.dart';

/// How patients see the doctor, and what their profile is made of.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.office});

  final Office office;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> with ReloadWhenShown {
  Office get _office => widget.office;

  @override
  void onShownAgain() => _office.loadAccount();

  /// After Google Business changed: it has a part in everything here.
  void _googleChanged() {
    _office.loadAccount();
    reload();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _office.account,
    builder: (context, account, _) {
      final profile = account?.profile;
      return DocMePage(
        maxWidth: DocMeLayout.maxContentWidth,
        children: [
          if (account == null || profile == null)
            // The shell loads it, and says so when it cannot.
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: CupertinoActivityIndicator(),
            )
          else
            TwoColumns(
              first: [
                _ProfileCard(office: _office, profile: profile),
                const SectionHeader('Can patients find you?'),
                ResultBuilder(
                  query: reloads,
                  load: () => _office.provider.services(_office.session),
                  builder: (context, services) =>
                      _ListingCard(account: account, services: services),
                ),
                const SectionHeader('Photos'),
                PhotosSection(office: _office, photos: profile.provider.photos),
              ],
              second: [
                const SectionHeader('Google Business'),
                GoogleBusinessCard(
                  office: _office,
                  reloads: reloads,
                  onChanged: _googleChanged,
                ),
                const SectionHeader('Reviews'),
                ReviewsSection(
                  office: _office,
                  provider: profile.provider,
                  reloads: reloads,
                ),
                const SectionHeader('Account'),
                ContentGroup(
                  children: [
                    ContentTile(
                      icon: CupertinoIcons.mail_solid,
                      accent: DocMeAccent.neutral,
                      title: _office.session.email,
                      subtitle: 'You sign in with this email',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                WaitButton(
                  label: 'Sign out',
                  quiet: true,
                  onTap: _office.signOut,
                ),
              ],
            ),
        ],
      );
    },
  );
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.office, required this.profile});

  final Office office;
  final OwnProfile profile;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final provider = profile.provider;
    final Provider(:averageRating, :googleRating, :latitude, :longitude) =
        provider;
    final place = [
      provider.address,
      provider.city,
      provider.region,
    ].nonNulls.where((part) => part.isNotEmpty).join(', ');
    final avatar = InitialsAvatar(
      initials: provider.initials,
      accent: DocMeAccent.primary,
      size: 72,
    );
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            spacing: 16,
            children: [
              if (provider.photos.firstOrNull case final photo?)
                ClipOval(
                  child: Image.network(
                    '${office.provider.resolve(photo.path)}',
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                    semanticLabel: 'Your first photo',
                    errorBuilder: (_, _, _) => avatar,
                  ),
                )
              else
                avatar,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        provider.fullName,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.6,
                          color: tokens.ink,
                        ),
                      ),
                    ),
                    MutedText('${provider.specialty} · ${provider.clinic}'),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _Fact(
                CupertinoIcons.star_fill,
                averageRating == null
                    ? 'New on DocMe'
                    : '${averageRating.toStringAsFixed(1)} on DocMe '
                          '(${provider.reviewCount})',
              ),
              if (googleRating != null)
                _Fact(
                  CupertinoIcons.star,
                  '${googleRating.toStringAsFixed(1)} on Google '
                  '(${provider.googleReviewCount})',
                ),
              if (provider.isVerified)
                const _Fact(CupertinoIcons.checkmark_seal_fill, 'Verified'),
              if (provider.yearsExperience > 0)
                _Fact(
                  CupertinoIcons.briefcase_fill,
                  '${provider.yearsExperience} years’ experience',
                ),
              if (provider.languages.isNotEmpty)
                _Fact(
                  CupertinoIcons.chat_bubble_fill,
                  provider.languages.join(', '),
                ),
              if (provider.phone case final phone? when phone.isNotEmpty)
                _Fact(CupertinoIcons.phone_fill, phone),
              if (place.isNotEmpty) _Fact(CupertinoIcons.map_pin, place),
              _Fact(CupertinoIcons.clock_fill, timezoneLabel(profile.timezone)),
            ],
          ),
          if (provider.bio case final bio? when bio.isNotEmpty)
            Text(
              bio,
              style: TextStyle(fontSize: 15, height: 1.45, color: tokens.ink),
            ),
          if (latitude != null && longitude != null)
            Semantics(
              container: true,
              child: DocMeButton.quiet(
                context,
                label: 'See the place on OpenStreetMap',
                icon: CupertinoIcons.map,
                onTap: () => openLink(context, mapPoint(latitude, longitude)),
              ),
            ),
          Semantics(
            container: true,
            child: DocMeButton(
              label: 'Edit profile',
              onTap: () => Navigator.of(context).push(
                CupertinoPageRoute<void>(
                  builder: (_) =>
                      EditProfilePage(office: office, profile: profile),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small icon followed by a few words.
class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.text);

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

class _ListingCard extends StatelessWidget {
  const _ListingCard({required this.account, required this.services});

  final ProviderAccount account;
  final List<OwnService> services;

  @override
  Widget build(BuildContext context) {
    final ProviderAccount(:isListed, :googleReviews, :reviewsNeeded) = account;
    final visible = services.where((service) => service.isPublished);
    final bookable = visible.any((service) => service.openingTimes.isNotEmpty);
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Text(
            isListed && visible.isNotEmpty
                ? 'Yes, patients can find you'
                : 'Not yet. This is what is missing:',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: DocMeTokens.of(context).ink,
            ),
          ),
          _Step(
            done: isListed,
            text: isListed
                ? 'Your profile is approved'
                : googleReviews == 0
                ? 'Connect Google Business and import your reviews. It takes '
                      '$reviewsNeeded reviews on Google'
                : 'Your clinic has $googleReviews of the $reviewsNeeded '
                      'reviews on Google it takes',
          ),
          _Step(
            done: visible.isNotEmpty,
            text: visible.isNotEmpty
                ? 'Patients can see a service of yours'
                : 'Make a service visible to patients, under Services',
          ),
          if (visible.isNotEmpty)
            _Step(
              done: bookable,
              text: bookable
                  ? 'It has opening times'
                  : 'Add opening times to it, or nobody can book',
            ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.done, required this.text});

  final bool done;
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Icon(
          done ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
          size: 20,
          color: done ? tokens.accent(DocMeAccent.primary) : tokens.inkMuted,
          semanticLabel: done ? 'Done' : 'Missing',
        ),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 15, height: 1.35, color: tokens.ink),
          ),
        ),
      ],
    );
  }
}
