import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

/// Marks content that is not the user's own. Without it, someone could take an
/// example medication or diagnosis for theirs.
class SampleDataNote extends StatelessWidget {
  const SampleDataNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return ContentCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        spacing: 10,
        children: [
          Icon(
            CupertinoIcons.info_circle_fill,
            size: 18,
            color: tokens.accent(DocMeAccent.info),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 14, color: tokens.ink),
            ),
          ),
        ],
      ),
    );
  }
}
