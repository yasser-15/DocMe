import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/docme_glass_theme.dart';
import '../theme/docme_layout.dart';
import '../theme/docme_palette.dart';

/// A page opened on top of the tabs, with a back button and optionally an
/// action bar that stays at the bottom.
class DetailPage extends StatelessWidget {
  const DetailPage({
    super.key,
    required this.title,
    required this.children,
    this.maxWidth = DocMeLayout.maxListWidth,
    this.actionBar,
  });

  final String title;
  final List<Widget> children;
  final double maxWidth;
  final Widget? actionBar;

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    final media = MediaQuery.of(context);
    final actionBar = this.actionBar;

    final appBar = GlassAppBar(
      leading: GlassIconButton(
        icon: Icon(CupertinoIcons.chevron_back, size: 20, color: tokens.ink),
        onPressed: () => Navigator.of(context).maybePop(),
        semanticLabel: 'Back',
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: tokens.ink,
        ),
      ),
    );

    // GlassScaffold does not inset its body, so report the bars as padding.
    final pagePadding = media.padding.copyWith(
      top: media.padding.top + appBar.preferredSize.height,
      bottom: actionBar == null ? media.padding.bottom : 0,
    );

    return GlassScaffold(
      background: const DocMeBackdrop(),
      backgroundColor: tokens.canvas,
      statusBarStyle: GlassStatusBarStyle.auto,
      appBar: appBar,
      bodyOverlays: [DocMeTopFade(height: pagePadding.top)],
      body: Column(
        children: [
          Expanded(
            child: MediaQuery(
              data: media.copyWith(padding: pagePadding),
              child: DocMePage(maxWidth: maxWidth, children: children),
            ),
          ),
          if (actionBar != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surface,
                border: Border(top: BorderSide(color: tokens.hairline)),
              ),
              child: SafeArea(
                top: false,
                child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: actionBar,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
