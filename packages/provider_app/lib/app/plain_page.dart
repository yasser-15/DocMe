import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// A narrow page without bars, for what comes before the tabs.
class PlainPage extends StatelessWidget {
  const PlainPage({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final title = this.title;
    return GlassScaffold(
      background: const DocMeBackdrop(),
      backgroundColor: tokens.canvas,
      statusBarStyle: GlassStatusBarStyle.auto,
      body: DocMePage(
        maxWidth: 440,
        children: [
          const SizedBox(height: 48),
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 32,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -1.2,
                    color: tokens.ink,
                  ),
                ),
              ),
            ),
          ...children,
        ],
      ),
    );
  }
}
