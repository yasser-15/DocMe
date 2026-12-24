import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/docme_palette.dart';
import 'controls.dart';

/// Opens a glass sheet with a title row and scrolling content.
///
/// Stays phone-width and centred on tablets and desktop, and always has a close
/// button because not every device can swipe it away.
Future<void> showDocMeSheet(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) {
  final width = MediaQuery.sizeOf(context).width;
  return GlassModalSheet.show<void>(
    context: context,
    halfSize: 0.6,
    horizontalMargin: math.max(8, (width - 560) / 2),
    builder: (sheetContext) {
      final tokens = DocMeTokens.of(sheetContext);
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: tokens.ink,
                    ),
                  ),
                ),
              ),
              Pressable(
                onTap: () => Navigator.of(sheetContext).pop(),
                semanticLabel: 'Close',
                borderRadius: const BorderRadius.all(Radius.circular(22)),
                child: SizedBox.square(
                  dimension: 44,
                  child: Icon(
                    CupertinoIcons.xmark,
                    size: 18,
                    color: tokens.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          builder(sheetContext),
        ],
      );
    },
  );
}
