import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/select_chip.dart';
import '../../app/text_field.dart';
import '../../data/problems.dart';

/// Asks what the visit is for. Calls [onChanged] with the text for the clinic,
/// which is empty until something was picked or written.
class ProblemSection extends StatefulWidget {
  const ProblemSection({
    super.key,
    required this.specialtySlug,
    required this.onChanged,
  });

  final String? specialtySlug;
  final ValueChanged<String> onChanged;

  @override
  State<ProblemSection> createState() => _ProblemSectionState();
}

class _ProblemSectionState extends State<ProblemSection> {
  /// With every problem picked too, this stays below the server's 1000.
  static const _maxWords = 700;

  final _words = TextEditingController();
  final _picked = <String>{};
  String? _duration;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _change([VoidCallback? change]) {
    if (change != null) setState(change);
    widget.onChanged(
      describeProblem(picked: _picked, words: _words.text, duration: _duration),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      fontSize: 14,
      color: DocMeTokens.of(context).inkMuted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('What is the problem?'),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            'Tap what fits, or use your own words. The clinic reads this before '
            'your visit. It sees nothing from your medical file.',
            style: muted,
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final problem in problemsFor(widget.specialtySlug))
              SelectChip(
                label: problem,
                selected: _picked.contains(problem),
                onTap: () => _change(() {
                  if (!_picked.remove(problem)) _picked.add(problem);
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        DocMeTextField(
          controller: _words,
          label: 'In your own words',
          capitalization: TextCapitalization.sentences,
          maxLength: _maxWords,
          maxLines: 4,
          onChanged: _change,
        ),
        const SizedBox(height: 16),
        Text('How long have you had it? (optional)', style: muted),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final duration in problemDurations)
              SelectChip(
                label: duration,
                selected: duration == _duration,
                onTap: () => _change(
                  () => _duration = duration == _duration ? null : duration,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'In an emergency, don’t wait for an appointment. Call your local '
          'emergency number.',
          style: muted,
        ),
      ],
    );
  }
}
