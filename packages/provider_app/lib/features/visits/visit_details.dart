import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../app/selectable.dart';
import '../../data/backend.dart';
import '../connections/browser.dart';
import '../connections/parts.dart';
import 'move_visit_page.dart';
import 'visit_text.dart';

/// Everything about a visit and what can be done with it. Follows the server
/// while it is open.
Future<void> showVisit(
  BuildContext context,
  Office office,
  ClinicVisit opened,
) => showDocMeSheet(
  context,
  title: opened.patientName,
  builder: (_) => ListenableBuilder(
    listenable: office.visits,
    builder: (context, _) {
      final visit = office.visits.latest(opened);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusBadge(visit.statusLabel, accent: visit.accent),
          ),
          VisitTime(visit: visit, now: office.now),
          VisitFacts(visit: visit),
          VisitContact(visit: visit),
          VisitActions(office: office, visit: visit),
          MutedText(
            '${formatPrice(visit.price, visit.currency)} · '
            'Asked for on ${formatDay(visit.createdAt)}',
          ),
        ],
      );
    },
  ),
);

/// When it is, and whether the doctor's own calendar has something else then.
class VisitTime extends StatelessWidget {
  const VisitTime({super.key, required this.visit, required this.now});

  final ClinicVisit visit;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        Text(
          '${formatComingDay(visit.startsAt, now)}, '
          '${formatSpan(context, visit.startsAt, visit.endsAt)}',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.3,
            color: tokens.ink,
          ),
        ),
        if (visit.overlapsCalendar && visit.status.isActive)
          _Line(
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            accent: DocMeAccent.emergency,
            child: Text(
              'Your calendar has something else at this time.',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: tokens.accent(DocMeAccent.emergency),
              ),
            ),
          ),
      ],
    );
  }
}

/// What the visit is, where, and why.
class VisitFacts extends StatelessWidget {
  const VisitFacts({super.key, required this.visit});

  final ClinicVisit visit;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final text = TextStyle(fontSize: 15, height: 1.4, color: tokens.ink);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        _Line(
          icon: visit.icon,
          child: Text(visit.what, style: text),
        ),
        if (visit.address.isNotEmpty)
          _Line(
            icon: CupertinoIcons.location_solid,
            isCentered: true,
            child: Row(
              spacing: 8,
              children: [
                Flexible(
                  child: Selectable(child: Text(visit.address, style: text)),
                ),
                _CopyButton(what: 'address', text: visit.address),
              ],
            ),
          ),
        if (visit.reason.isNotEmpty)
          _Line(
            icon: CupertinoIcons.text_bubble_fill,
            child: Text(visit.reason, style: text),
          ),
        if (visit.isCancelled)
          _Line(
            icon: CupertinoIcons.xmark_circle_fill,
            child: Text(
              visit.cancelledByClinic
                  ? 'Cancelled by the clinic'
                  : 'Cancelled by the patient',
              style: text,
            ),
          ),
        if (visit.clinicNote.isNotEmpty)
          _Line(
            icon: CupertinoIcons.pencil,
            child: Text('You wrote: ${visit.clinicNote}', style: text),
          ),
      ],
    );
  }
}

/// The phone number, to call and to copy.
class VisitContact extends StatelessWidget {
  const VisitContact({super.key, required this.visit});

  final ClinicVisit visit;

  @override
  Widget build(BuildContext context) {
    final phone = visit.patientPhone;
    // The server keeps the number of a visit that is over to itself.
    if (!visit.status.isActive) return const SizedBox.shrink();
    if (phone.isEmpty) return const MutedText('No phone number was given.');
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Selectable(
          child: Text(
            phone,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: DocMeTokens.of(context).ink,
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconAction(
              icon: CupertinoIcons.phone_fill,
              label: 'Call ${visit.patientName}',
              onTap: () => openLink(
                context,
                Uri(
                  scheme: 'tel',
                  path: phone.replaceAll(RegExp('[^0-9+]'), ''),
                ),
                sameTab: true,
              ),
            ),
            _CopyButton(what: 'phone number', text: phone),
          ],
        ),
      ],
    );
  }
}

/// What can be done with a visit in its state.
class VisitActions extends StatelessWidget {
  const VisitActions({super.key, required this.office, required this.visit});

  final Office office;
  final ClinicVisit visit;

  Future<void> _tell(BuildContext context, Future<DocMeFailure?> change) async {
    final failure = await change;
    if (failure != null && context.mounted) {
      await showNotAvailable(
        context,
        title: 'Not changed',
        message: failure.message,
      );
    }
  }

  Future<void> _cancel(BuildContext context) async {
    var note = '';
    while (true) {
      final written = await _askNote(context, visit, note);
      if (written == null) return;
      note = written;
      final failure = await office.visits.cancel(visit, note);
      if (failure == null) return;
      if (!context.mounted) return;
      await showNotAvailable(
        context,
        title: 'Not changed',
        message: failure.message,
      );
      // Asks again with the same note only when that could help.
      if (!failure.isRetryable || !context.mounted) return;
    }
  }

  Future<void> _noShow(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Did ${visit.patientName} not come?',
      message: 'The patient sees this, and it cannot be changed later.',
      action: 'Did not come',
    );
    if (sure && context.mounted) {
      await _tell(context, office.visits.markNoShow(visit));
    }
  }

  @override
  Widget build(BuildContext context) {
    final started = visit.hasStarted(office.now);
    final requested = visit.status == AppointmentStatus.requested;
    if (!visit.status.isActive) return const SizedBox.shrink();
    if (requested && started) {
      return const MutedText('The time has passed without an answer.');
    }
    final wait = office.visits.isSending(visit);
    VoidCallback? unlessBusy(FutureOr<void> Function() action) =>
        wait ? null : action;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (started) ...[
          DocMeButton(
            label: 'Done',
            onTap: unlessBusy(
              () => _tell(context, office.visits.complete(visit)),
            ),
          ),
          DocMeButton.quiet(
            context,
            label: 'Did not come',
            onTap: unlessBusy(() => _noShow(context)),
          ),
        ] else ...[
          if (requested)
            DocMeButton(
              label: 'Confirm',
              onTap: unlessBusy(
                () => _tell(context, office.visits.confirm(visit)),
              ),
            ),
          DocMeButton.quiet(
            context,
            label: 'Another time',
            onTap: unlessBusy(() => openMoveVisit(context, office, visit)),
          ),
          DocMeButton.quiet(
            context,
            label: requested ? 'Decline' : 'Cancel visit',
            onTap: unlessBusy(() => _cancel(context)),
          ),
        ],
      ],
    );
  }
}

/// The longest note the server takes.
const noteLength = 300;

/// Asks whether to cancel, with a note. Null when it stays as it is.
Future<String?> _askNote(
  BuildContext context,
  ClinicVisit visit,
  String note,
) => showCupertinoDialog<String>(
  context: context,
  barrierDismissible: true,
  builder: (_) => _NoteDialog(visit: visit, note: note),
);

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.visit, required this.note});

  final ClinicVisit visit;
  final String note;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _note = TextEditingController(text: widget.note);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final visit = widget.visit;
    final requested = visit.status == AppointmentStatus.requested;
    return CupertinoAlertDialog(
      title: Text(requested ? 'Decline this request?' : 'Cancel this visit?'),
      content: Column(
        spacing: 12,
        children: [
          Text(
            '${visit.patientName}, ${formatDay(visit.startsAt)}, '
            '${formatTime(context, visit.startsAt)}. The patient is told in '
            'DocMe and reads your note.',
          ),
          CupertinoTextField(
            controller: _note,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            maxLength: noteLength,
            placeholder: 'Note for the patient (optional)',
            textCapitalization: TextCapitalization.sentences,
            style: TextStyle(fontSize: 16, color: tokens.ink),
            placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
          ),
        ],
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Keep it'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          child: Text(requested ? 'Decline' : 'Cancel visit'),
        ),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.child,
    this.accent,
    this.isCentered = false,
  });

  final IconData icon;
  final Widget child;
  final DocMeAccent? accent;

  /// Whether the icon is halfway down [child] instead of at its first line.
  final bool isCentered;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final accent = this.accent;
    return Row(
      crossAxisAlignment: isCentered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Padding(
          padding: EdgeInsets.only(top: isCentered ? 0 : 3),
          child: Icon(
            icon,
            size: 15,
            color: accent == null ? tokens.inkMuted : tokens.accent(accent),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.what, required this.text});

  final String what;
  final String text;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  @override
  void didUpdateWidget(_CopyButton old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _copied = false;
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => IconAction(
    icon: _copied ? CupertinoIcons.checkmark_alt : CupertinoIcons.doc_on_doc,
    label: _copied ? 'Copied the ${widget.what}' : 'Copy the ${widget.what}',
    onTap: _copy,
  );
}
