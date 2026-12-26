import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/selectable.dart';
import '../../data/backend.dart';
import '../connections/parts.dart';
import 'calendar_row.dart';

/// Calendars read through their iCal address.
class CalendarLinks extends StatefulWidget {
  const CalendarLinks({
    super.key,
    required this.office,
    required this.calendars,
    required this.onChanged,
  });

  final Office office;
  final List<OwnCalendar> calendars;
  final VoidCallback onChanged;

  @override
  State<CalendarLinks> createState() => _CalendarLinksState();
}

class _CalendarLinksState extends State<CalendarLinks> {
  final _link = TextEditingController();
  final _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _link.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final link = _link.text.trim();
    final name = _name.text.trim();
    final isLink = RegExp(
      r'^(https?|webcal)://\S+$',
      caseSensitive: false,
    ).hasMatch(link);
    setState(
      () => _problem = isLink
          ? null
          : 'Paste the whole link. It starts with https:// or webcal://.',
    );
    if (!isLink) return;
    final result = await widget.office.provider.addCalendarLink(
      widget.office.session,
      url: link,
      name: name.isEmpty ? 'My calendar' : name,
    );
    if (!mounted) return;
    if (result case Err(:final failure)) {
      // The sentence is about the only link there is.
      setState(() => _problem = failure.message.replaceFirst('Url: ', ''));
    } else {
      _link.clear();
      _name.clear();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) => ContentCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        for (final calendar in widget.calendars)
          CalendarRow(
            office: widget.office,
            calendar: calendar,
            onRemoved: widget.onChanged,
          ),
        const MutedText(
          'Paste the link (iCal address) of a calendar. DocMe only reads when '
          'you are busy; visits cannot be added through a link.',
        ),
        LabeledField(
          controller: _link,
          label: 'Link of the calendar',
          hint: 'https://…/basic.ics',
          keyboard: TextInputType.url,
        ),
        LabeledField(
          controller: _name,
          label: 'Name, so that you recognise it',
          hint: 'Such as Hospital shifts',
          capitalization: TextCapitalization.sentences,
          onSubmitted: _add,
        ),
        if (_problem case final problem?) ProblemText(problem),
        WaitButton(label: 'Add this calendar', quiet: true, onTap: _add),
        const _HowTo(
          'Where is the link in Google Calendar?',
          'On a computer, open Google Calendar and then Settings. Choose your '
              'calendar on the left, then Integrate calendar. Copy the “Secret '
              'address in iCal format”.',
        ),
        const _HowTo(
          'Where is the link in Outlook?',
          'In Outlook on the web, open Settings, Calendar, Shared calendars. '
              'Under Publish a calendar, choose yours and that people only see '
              'when you are busy, then Publish. Copy the ICS link.',
        ),
        const _HowTo(
          'Where is the link in Apple Calendar?',
          'It has to be an iCloud calendar. In Calendar, open the sharing '
              'settings of your calendar, turn on Public Calendar and copy the '
              'link. Anyone who has this link can read the calendar.',
        ),
      ],
    ),
  );
}

/// The address where any calendar app can read the visits.
class VisitFeedCard extends StatefulWidget {
  const VisitFeedCard({
    super.key,
    required this.office,
    required this.link,
    required this.onChanged,
  });

  final Office office;
  final Uri link;
  final VoidCallback onChanged;

  @override
  State<VisitFeedCard> createState() => _VisitFeedCardState();
}

class _VisitFeedCardState extends State<VisitFeedCard> {
  /// The link that was copied: a new one was not.
  Uri? _copied;
  String? _problem;

  Future<void> _copy() async {
    final link = widget.link;
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: '$link'));
    } on PlatformException {
      copied = false;
    }
    if (!mounted) return;
    setState(() {
      _copied = copied ? link : null;
      _problem = copied
          ? null
          : 'Your browser did not allow it. Select the link and copy it.';
    });
  }

  Future<void> _reset() async {
    final sure = await confirm(
      context,
      title: 'Make a new link?',
      message:
          'The old link stops working everywhere. Add the new one again to each '
          'app that shows your visits.',
      action: 'Make a new link',
    );
    if (!sure) return;
    final result = await widget.office.provider.resetFeed(
      widget.office.session,
    );
    if (!mounted) return;
    if (await saved(context, Future.value(result.failureOrNull))) {
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          const MutedText(
            'Add this link to a calendar app to see your confirmed visits '
            'there. Apps look for changes only now and then: it can take hours '
            'until a new visit shows up.',
          ),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surfaceMuted,
              borderRadius: const BorderRadius.all(Radius.circular(14)),
            ),
            child: Selectable(
              child: Text(
                '${widget.link}',
                style: TextStyle(fontSize: 14, color: tokens.ink),
              ),
            ),
          ),
          Text(
            'Keep it to yourself. Whoever has this link can see the names of '
            'your patients.',
            style: TextStyle(
              fontSize: 15,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          ),
          if (_problem case final problem?) ProblemText(problem),
          Semantics(
            liveRegion: true,
            child: WaitButton(
              label: _copied == widget.link ? 'Copied' : 'Copy the link',
              icon: CupertinoIcons.doc_on_doc,
              onTap: _copy,
            ),
          ),
          const _HowTo(
            'Add it to Google Calendar',
            'On a computer, open Google Calendar. Next to Other calendars, '
                'press + and choose From URL. Paste the link and add it.',
          ),
          const _HowTo(
            'Add it to Outlook',
            'In Outlook on the web, open the calendar and choose Add calendar, '
                'then Subscribe from web. Paste the link and import it.',
          ),
          const _HowTo(
            'Add it to Apple Calendar',
            'On an iPhone, open Calendar and then Calendars, Add Calendar, Add '
                'Subscription Calendar. On a Mac, choose File, New Calendar '
                'Subscription. Paste the link.',
          ),
          WaitButton(label: 'Make a new link', quiet: true, onTap: _reset),
        ],
      ),
    );
  }
}

/// A question that shows its answer when pressed.
class _HowTo extends StatefulWidget {
  const _HowTo(this.title, this.answer);

  final String title;
  final String answer;

  @override
  State<_HowTo> createState() => _HowToState();
}

class _HowToState extends State<_HowTo> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          expanded: _open,
          child: Pressable(
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(fontSize: 15, color: tokens.ink),
                    ),
                  ),
                  Icon(
                    _open
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 15,
                    color: tokens.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open) MutedText(widget.answer),
      ],
    );
  }
}
