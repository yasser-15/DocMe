import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import '../connections/parts.dart';
import '../connections/service_card.dart';

/// Connects the clinic on Google and imports from it.
class GoogleBusinessCard extends StatelessWidget {
  const GoogleBusinessCard({
    super.key,
    required this.office,
    required this.reloads,
    required this.onChanged,
  });

  final Office office;
  final int reloads;

  /// Called after an import and after disconnecting.
  final VoidCallback onChanged;

  Future<Result<(OutsideConnection, GoogleClinic?)>> _load() async {
    final connections = await office.provider.connections(office.session);
    switch (connections) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final connection = value.firstWhere(
          (c) => c.service == OutsideService.googleBusiness,
        );
        if (!connection.isConnected) return Ok((connection, null));
        final clinic = await office.provider.googleClinic(office.session);
        return clinic.map((clinic) => (connection, clinic));
    }
  }

  @override
  Widget build(BuildContext context) => ResultBuilder(
    query: reloads,
    load: _load,
    builder: (context, state) {
      final (connection, clinic) = state;
      return ServiceCard(
        office: office,
        connection: connection,
        icon: CupertinoIcons.building_2_fill,
        purpose:
            'Shows that the clinic is yours, and imports its reviews. You can '
            'also take over its address, phone and photos.',
        onDisconnect:
            'The reviews and photos imported from Google are removed from '
            'DocMe, and so is its rating on Google. Your clinic’s name, address '
            'and phone stay, and so do the photos you added yourself. If '
            'patients can find you now, they still can.',
        onChanged: onChanged,
        children: connection.needsSignIn
            ? const []
            : [
                if (clinic == null)
                  _ChooseClinic(office: office, onImported: onChanged)
                else
                  _Imported(
                    office: office,
                    clinic: clinic,
                    onImported: onChanged,
                  ),
              ],
      );
    },
  );
}

/// The clinic that was imported, and importing it again.
class _Imported extends StatefulWidget {
  const _Imported({
    required this.office,
    required this.clinic,
    required this.onImported,
  });

  final Office office;
  final GoogleClinic clinic;
  final VoidCallback onImported;

  @override
  State<_Imported> createState() => _ImportedState();
}

class _ImportedState extends State<_Imported> {
  bool _choosing = false;
  String? _problem;

  /// Only the reviews: the doctor may have corrected the details since.
  Future<void> _again() async {
    final office = widget.office;
    setState(() => _problem = null);
    final result = await office.provider.importGoogleClinic(
      office.session,
      OutsideChoice(id: widget.clinic.id, name: widget.clinic.name),
      details: false,
    );
    if (!mounted) return;
    if (result case Err(:final failure)) {
      setState(() => _problem = failure.message);
    } else {
      widget.onImported();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_choosing) {
      return _ChooseClinic(
        office: widget.office,
        onImported: () {
          setState(() => _choosing = false);
          widget.onImported();
        },
      );
    }
    final GoogleClinic(:name, :reviewCount, :averageRating, :importedAt) =
        widget.clinic;
    final problem = _problem ?? widget.clinic.problem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 2,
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
              [
                averageRating == null
                    ? 'No reviews on Google yet'
                    : '${averageRating.toStringAsFixed(1)} on Google '
                          '($reviewCount)',
                if (importedAt != null)
                  'Last import: ${formatRecentDay(importedAt.toLocal(), widget.office.now)}, '
                      '${formatTime(context, importedAt)}',
              ].join('\n'),
            ),
          ],
        ),
        if (problem.isNotEmpty) ProblemText(problem),
        WaitButton(
          label: 'Import the reviews again',
          quiet: true,
          onTap: _again,
        ),
        Semantics(
          container: true,
          child: DocMeButton.quiet(
            context,
            label: 'Import the details, or another clinic',
            onTap: () => setState(() => _choosing = true),
          ),
        ),
      ],
    );
  }
}

class _ChooseClinic extends StatefulWidget {
  const _ChooseClinic({required this.office, required this.onImported});

  final Office office;
  final VoidCallback onImported;

  @override
  State<_ChooseClinic> createState() => _ChooseClinicState();
}

class _ChooseClinicState extends State<_ChooseClinic> {
  OutsideChoice? _clinic;
  bool _details = false;
  String? _problem;

  Future<void> _import(OutsideChoice clinic) async {
    final office = widget.office;
    setState(() => _problem = null);
    final result = await office.provider.importGoogleClinic(
      office.session,
      clinic,
      details: _details,
    );
    if (!mounted) return;
    if (result case Err(:final failure)) {
      setState(() => _problem = failure.message);
    } else {
      widget.onImported();
    }
  }

  @override
  Widget build(BuildContext context) => ResultBuilder(
    load: () =>
        widget.office.provider.googleClinicChoices(widget.office.session),
    builder: (context, clinics) {
      if (clinics.isEmpty) {
        return const MutedText(
          'This Google account manages no clinic. Disconnect it and connect '
          'the one you use for Google Business.',
        );
      }
      final clinic = _clinic ?? (clinics.length == 1 ? clinics.first : null);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          const MutedText('Which clinic is yours?'),
          for (final option in clinics)
            ChoiceRow(
              title: option.name,
              detail: option.detail,
              selected: option.id == clinic?.id,
              onTap: () => setState(() => _clinic = option),
            ),
          LabeledSwitch(
            title: 'Also take over the details',
            message:
                'Replaces the clinic’s name, address, phone and place on the '
                'map in your profile, and adds the photos from Google.',
            value: _details,
            onChanged: (value) => setState(() => _details = value),
          ),
          if (_problem case final problem?) ProblemText(problem),
          WaitButton(
            label: _details
                ? 'Import reviews and details'
                : 'Import the reviews',
            onTap: clinic == null ? null : () => _import(clinic),
          ),
        ],
      );
    },
  );
}
