import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/detail_page.dart';
import '../../app/formats.dart';
import '../../app/not_available.dart';
import '../../app/result_builder.dart';
import '../../data/app_settings.dart';
import '../../data/backend.dart';
import '../../data/location.dart';
import '../appointments/calendar_offer.dart';
import '../settings/home_address.dart';
import 'booking_section.dart';
import 'problem_section.dart';
import 'provider_facts.dart';

/// Who the provider is, what patients say, and when they can be seen.
class ProviderPage extends StatefulWidget {
  const ProviderPage({super.key, required this.listing, required this.account});

  final ProviderListing listing;
  final Account account;

  @override
  State<ProviderPage> createState() => _ProviderPageState();
}

class _ProviderPageState extends State<ProviderPage> {
  final _problemKey = GlobalKey();
  final _bookingKey = GlobalKey();

  /// What the visit is for. Nothing is sent while it is empty.
  String _problem = '';
  late ServiceOffering _service = widget.listing.services.first;
  DateTime? _start;
  bool _sending = false;

  /// Counts reloads of the open times.
  int _attempt = 0;

  /// The next thing to answer.
  void _showBooking() => Scrollable.ensureVisible(
    (_problem.isEmpty ? _problemKey : _bookingKey).currentContext!,
    // Leaves room for the app bar the page scrolls under.
    alignment: 0.15,
    duration: const Duration(milliseconds: 300),
    curve: Curves.easeOut,
  );

  Future<void> _request(DateTime start) async {
    final service = _service;
    final clinic = widget.listing.provider.clinic;
    setState(() => _sending = true);
    final result = await widget.account.appointments.request(
      service,
      start,
      reason: _problem,
      address: service.visitMode == VisitMode.homeVisit
          ? SettingsScope.of(context).homeAddress
          : null,
    );
    if (!mounted) return;
    setState(() => _sending = false);

    switch (result) {
      case Ok():
        await showNotAvailable(
          context,
          title: 'Request sent',
          message:
              '${service.name}, ${formatDay(start)} at '
              '${formatTime(context, start)}.\n\n'
              '${clinic == null || clinic.isEmpty ? 'The clinic' : clinic} '
              'still has to confirm it. You’ll find it on Today.',
        );
        if (!mounted) return;
        await offerCalendar(context, widget.account);
        if (mounted) Navigator.of(context).pop();
      case Err(:final failure):
        // Someone else may have taken the time, so load what is left.
        final taken = failure.kind == DocMeFailureKind.conflict;
        if (taken) {
          setState(() {
            _start = null;
            _attempt++;
          });
        }
        await showNotAvailable(
          context,
          title: taken ? 'That time is no longer open' : 'Not sent',
          message: failure.message,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final listing = widget.listing;
    final about = [
      _Header(
        provider: listing.provider,
        location: widget.account.location.value,
      ),
      const SectionHeader('Testimonials'),
      ResultBuilder(
        load: () => widget.account.reviews(listing.provider),
        builder: (context, reviews) => reviews.isEmpty
            ? const EmptyState(
                icon: CupertinoIcons.star,
                title: 'No reviews yet',
                message: 'Patients can review a visit once it is completed.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  for (final review in reviews) _Testimonial(review: review),
                ],
              ),
      ),
    ];
    final booking = [
      // Empty, because a section taller than the screen would scroll its own
      // title out of view.
      SizedBox(key: _problemKey),
      ProblemSection(
        specialtySlug: listing.provider.specialtySlug,
        onChanged: (problem) => setState(() => _problem = problem),
      ),
      SizedBox(key: _bookingKey),
      BookingSection(
        account: widget.account,
        services: listing.services,
        service: _service,
        attempt: _attempt,
        start: _start,
        onService: (service) => setState(() {
          _service = service;
          _start = null;
        }),
        onStart: (start) => setState(() => _start = start),
      ),
    ];

    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );

    final width =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    final twoColumns =
        width - 2 * DocMeLayout.gutter(width) >=
        DocMeLayout.twoColumnBreakpoint;

    return DetailPage(
      title: listing.provider.specialty ?? 'Provider',
      maxWidth: DocMeLayout.maxContentWidth,
      actionBar: _actionBar(context, twoColumns: twoColumns),
      children: [
        if (twoColumns)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 24,
            children: [
              Expanded(child: column(about)),
              Expanded(child: column(booking)),
            ],
          )
        else
          column([...about, ...booking]),
      ],
    );
  }

  Widget _actionBar(BuildContext context, {required bool twoColumns}) {
    final tokens = DocMeTokens.of(context);
    final service = _service;
    final price = formatPrice(service.price, service.currency);
    final start = _start;
    final needsAddress =
        service.visitMode == VisitMode.homeVisit &&
        SettingsScope.of(context).homeAddress.isEmpty;

    final summary = Text(
      start == null
          ? '${service.name} · $price'
          : '${service.name} · $price\n'
                '${formatDay(start)}, ${formatTime(context, start)}',
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: tokens.ink,
      ),
    );
    final button = start == null
        ? DocMeButton(
            label: 'Choose a time',
            // With two columns the times are already in view.
            onTap: twoColumns ? null : _showBooking,
          )
        : _problem.isEmpty
        ? DocMeButton(label: 'Say what the problem is', onTap: _showBooking)
        : needsAddress
        ? DocMeButton(
            label: 'Add your address',
            onTap: () => editHomeAddress(context),
          )
        : DocMeButton(
            label: _sending ? 'Sending…' : 'Request appointment',
            onTap: _sending ? null : () => _request(start),
          );

    // Side by side unless the text is too large to share the row.
    return MediaQuery.textScalerOf(context).scale(10) > 13
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [summary, button],
          )
        : Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 12,
            children: [
              Flexible(child: summary),
              Flexible(child: button),
            ],
          );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.provider, required this.location});

  final Provider provider;
  final LatLng? location;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          Row(
            spacing: 16,
            children: [
              InitialsAvatar(
                initials: provider.initials,
                accent: accentFor(provider),
                size: 64,
              ),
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
            runSpacing: 8,
            children: [
              ratingFact(provider),
              ?distanceFact(context, provider, location),
              if (provider.isVerified)
                const Fact(CupertinoIcons.checkmark_seal_fill, 'Verified'),
              if (provider.yearsExperience > 0)
                Fact(
                  CupertinoIcons.briefcase_fill,
                  '${provider.yearsExperience} years’ experience',
                ),
              if (provider.languages.isNotEmpty)
                Fact(
                  CupertinoIcons.chat_bubble_fill,
                  provider.languages.join(', '),
                ),
            ],
          ),
          if (provider.bio case final bio? when bio.isNotEmpty)
            Text(
              bio,
              style: TextStyle(fontSize: 15, height: 1.45, color: tokens.ink),
            ),
        ],
      ),
    );
  }
}

class _Testimonial extends StatelessWidget {
  const _Testimonial({required this.review});

  final Rating review;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    // One stop per testimonial for screen readers.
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
            Text(
              review.review!,
              style: TextStyle(fontSize: 15, height: 1.4, color: tokens.ink),
            ),
            Text(
              'Patient, ${formatMonth(review.createdAt)}',
              style: TextStyle(fontSize: 13.5, color: tokens.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}
