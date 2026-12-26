import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';

/// A calendar DocMe reads: when it last did, what is wrong, and removing it.
class CalendarRow extends StatelessWidget {
  const CalendarRow({
    super.key,
    required this.office,
    required this.calendar,
    required this.onRemoved,
  });

  final Office office;
  final OwnCalendar calendar;
  final VoidCallback onRemoved;

  Future<void> _remove(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Remove ${calendar.name}?',
      message: [
        'Its busy times are then open for visits.',
        if (calendar.addsVisits) 'Visits DocMe added to it are taken out.',
        'The calendar itself stays.',
      ].join(' '),
      action: 'Remove',
    );
    if (!sure) return;
    final result = await office.provider.deleteCalendar(
      office.session,
      calendar,
    );
    if (!context.mounted) return;
    if (await saved(context, Future.value(result.failureOrNull))) onRemoved();
  }

  @override
  Widget build(BuildContext context) {
    final OwnCalendar(:name, :syncedAt, :problem, :addsVisits) = calendar;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(
                name,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: DocMeTokens.of(context).ink,
                ),
              ),
              MutedText(
                syncedAt == null
                    ? 'Not read yet'
                    : 'Last read: '
                          '${formatRecentDay(syncedAt.toLocal(), office.now)}, '
                          '${formatTime(context, syncedAt)}',
              ),
              if (problem.isNotEmpty) ProblemText(problem),
              if (addsVisits)
                const StatusBadge(
                  'Visits are added here',
                  accent: DocMeAccent.primary,
                ),
            ],
          ),
        ),
        IconAction(
          icon: CupertinoIcons.trash,
          label: 'Remove $name',
          onTap: () => _remove(context),
        ),
      ],
    );
  }
}
