import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

/// Layout rules shared by every screen. All decisions use the width that is
/// actually available, never the device type, so phones, tablets, foldables,
/// split-screen and desktop windows all take the same path.
abstract final class DocMeLayout {
  /// From this width, navigation moves from the bottom bar to a side rail.
  static const railBreakpoint = 600.0;

  /// From this content width, a screen may use two columns.
  static const twoColumnBreakpoint = 640.0;

  static const maxContentWidth = 1080.0;

  /// Comfortable line length for screens that are a single list.
  static const maxListWidth = 720.0;

  static double gutter(double width) => width < 360
      ? 16
      : width < railBreakpoint
      ? 20
      : 28;
}

/// A scrolling page.
///
/// Insets its content by the ambient [MediaQuery] padding, so whoever draws
/// chrome over the page (app bar, tab bar) reports it there and nothing is ever
/// hidden underneath. Centres the content once it reaches [maxWidth].
class DocMePage extends StatelessWidget {
  const DocMePage({
    super.key,
    required this.children,
    this.maxWidth = DocMeLayout.maxListWidth,
  });

  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth - safe.horizontal;
        final side = math.max(
          DocMeLayout.gutter(available),
          (available - maxWidth) / 2,
        );
        return ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            safe.left + side,
            safe.top + 12,
            safe.right + side,
            safe.bottom + 20,
          ),
          children: children,
        );
      },
    );
  }
}

/// Lays children out in as many equal columns as fit at [minItemWidth].
///
/// Rows size to their tallest child rather than a fixed aspect ratio, so large
/// accessibility text grows a card instead of overflowing it.
class AdaptiveGrid extends StatelessWidget {
  const AdaptiveGrid({
    super.key,
    required this.children,
    required this.minItemWidth,
    this.spacing = 12,
  });

  final List<Widget> children;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns =
            ((constraints.maxWidth + spacing) / (minItemWidth + spacing))
                .floor()
                .clamp(1, math.max(1, children.length))
                .toInt();
        if (columns == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: spacing,
            children: children,
          );
        }
        return Column(
          spacing: spacing,
          children: [
            for (var row = 0; row < children.length; row += columns)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: spacing,
                  children: [
                    for (var i = row; i < row + columns; i++)
                      Expanded(
                        child: i < children.length
                            ? children[i]
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
