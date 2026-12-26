import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/device_timezone.dart';
import '../../data/backend.dart';
import '../connections/parts.dart';
import '../profile/timezone_picker.dart';
import 'found_card.dart';
import 'visit_details.dart';
import 'week_section.dart';

/// Requests that wait for an answer, then the week.
class VisitsScreen extends StatefulWidget {
  const VisitsScreen({
    super.key,
    required this.office,
    required this.onServices,
    required this.onProfile,
  });

  final Office office;

  /// Open those tabs.
  final VoidCallback onServices;
  final VoidCallback onProfile;

  @override
  State<VisitsScreen> createState() => _VisitsScreenState();
}

class _VisitsScreenState extends State<VisitsScreen> {
  String? _deviceZone;

  @override
  void initState() {
    super.initState();
    _loadZone();
  }

  Future<void> _loadZone() async {
    final zone = await deviceTimezone();
    if (mounted) setState(() => _deviceZone = zone);
  }

  @override
  Widget build(BuildContext context) {
    final office = widget.office;
    final visits = office.visits;
    return ListenableBuilder(
      listenable: Listenable.merge([visits, office.account]),
      builder: (context, _) {
        final account = office.account.value;
        final requests = visits.requests;
        final failure = visits.failure;
        final hasService = visits.hasPublishedService;
        final clinicZone = account?.profile?.timezone;
        final deviceZone = _deviceZone;
        return DocMePage(
          maxWidth: DocMeLayout.maxContentWidth,
          children: [
            if (account != null &&
                hasService != null &&
                !(account.isListed && hasService))
              FoundCard(
                account: account,
                hasService: hasService,
                onServices: widget.onServices,
                onProfile: widget.onProfile,
              ),
            if (requests == null && failure == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: CupertinoActivityIndicator(),
              )
            else if (requests == null)
              LoadFailure(failure: failure!, onRetry: visits.refresh)
            else ...[
              if (failure != null) _Stale(office: office, failure: failure),
              SectionHeader(
                'Waiting for your answer',
                trailing: requests.isEmpty ? null : Text('${requests.length}'),
              ),
              if (requests.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: MutedText('No requests right now.'),
                ),
              for (final request in requests)
                Padding(
                  key: ValueKey(request.id),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _RequestCard(office: office, visit: request),
                ),
              WeekSection(office: office),
              if (deviceZone != null &&
                  clinicZone != null &&
                  deviceZone != clinicZone)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                  child: MutedText(
                    'Times are shown in ${timezoneLabel(deviceZone)}, the time '
                    'zone of this device. Your profile says '
                    '${timezoneLabel(clinicZone)}.',
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

/// Says that what is on the screen may be old.
class _Stale extends StatelessWidget {
  const _Stale({required this.office, required this.failure});

  final Office office;
  final DocMeFailure failure;

  @override
  Widget build(BuildContext context) {
    final at = office.visits.refreshedAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          ProblemText(
            '${failure.message}'
            '${at == null ? '' : ' This is from ${formatTime(context, at)}.'}',
          ),
          WaitButton(
            label: 'Try again',
            quiet: true,
            onTap: office.visits.refresh,
          ),
        ],
      ),
    );
  }
}

/// All a secretary needs to phone the patient and answer.
class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.office, required this.visit});

  final Office office;
  final ClinicVisit visit;

  @override
  Widget build(BuildContext context) {
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Semantics(
          header: true,
          child: Text(
            visit.patientName,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.4,
              color: DocMeTokens.of(context).ink,
            ),
          ),
        ),
        VisitFacts(visit: visit),
      ],
    );
    final answer = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        VisitTime(visit: visit, now: office.now),
        VisitContact(visit: visit),
        VisitActions(office: office, visit: visit),
      ],
    );
    return FocusTraversalGroup(
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: ContentCard(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final room =
                  constraints.maxWidth /
                  MediaQuery.textScalerOf(context).scale(1);
              return room < DocMeLayout.twoColumnBreakpoint
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 16,
                      children: [about, answer],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 24,
                      children: [
                        Expanded(child: about),
                        Expanded(child: answer),
                      ],
                    );
            },
          ),
        ),
      ),
    );
  }
}
